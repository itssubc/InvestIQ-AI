
-- ============================================================================
-- InvestIQ AI — Corrected Supabase PostgreSQL Schema
-- Migration: 001_initial_schema.sql
--
-- Creates 12 tables, indexes, constraints, triggers, RLS policies
-- and explicit database permissions.
--
-- Security:
-- 1. User-owned records are protected by auth.uid() and RLS.
-- 2. Public fund catalogue is read-only for anon/authenticated.
-- 3. Financial data is written by trusted backend services.
-- 4. Recommendation runs/items are backend-written only.
-- 5. Assistant/system messages are backend-written only.
-- 6. User records are isolated by ownership.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================================
-- 0. SHARED TRIGGER FUNCTIONS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- Automatically create a profile when a user signs up.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (id, full_name)
  VALUES (
    NEW.id,
    NULLIF(trim(COALESCE(NEW.raw_user_meta_data ->> 'full_name', '')), '')
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.handle_new_user()
FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 1. PROFILES
-- ============================================================================

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name text,
  preferred_currency text NOT NULL DEFAULT 'INR'
    CONSTRAINT chk_profiles_currency
    CHECK (preferred_currency IN ('USD', 'INR')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER trg_profiles_updated_at
BEFORE UPDATE ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;

CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.handle_new_user();

-- ============================================================================
-- 2. RISK ASSESSMENTS
-- ============================================================================

CREATE TABLE public.risk_assessments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,

  horizon_score smallint NOT NULL
    CONSTRAINT chk_ra_horizon CHECK (horizon_score BETWEEN 1 AND 4),

  goal_score smallint NOT NULL
    CONSTRAINT chk_ra_goal CHECK (goal_score BETWEEN 1 AND 4),

  risk_tolerance_score smallint NOT NULL
    CONSTRAINT chk_ra_risk_tol CHECK (risk_tolerance_score BETWEEN 1 AND 4),

  loss_tolerance_score smallint NOT NULL
    CONSTRAINT chk_ra_loss_tol CHECK (loss_tolerance_score BETWEEN 1 AND 4),

  capacity_score smallint NOT NULL
    CONSTRAINT chk_ra_capacity CHECK (capacity_score BETWEEN 1 AND 4),

  total_score smallint NOT NULL
    CONSTRAINT chk_ra_total_score CHECK (total_score BETWEEN 5 AND 20),

  max_score smallint NOT NULL DEFAULT 20
    CONSTRAINT chk_ra_max_score CHECK (max_score = 20),

  score_percentage smallint GENERATED ALWAYS AS (
    ROUND((total_score::numeric / max_score::numeric) * 100)::smallint
  ) STORED,

  risk_tier text NOT NULL
    CONSTRAINT chk_ra_risk_tier
    CHECK (risk_tier IN ('Conservative', 'Moderate', 'Aggressive')),

  horizon_guarded boolean NOT NULL DEFAULT false,
  explanation text NOT NULL,
  horizon_fit text NOT NULL,

  matched_category_ids text[] NOT NULL DEFAULT ARRAY[]::text[]
    CONSTRAINT chk_ra_matched_cats
    CHECK (
      matched_category_ids <@
      ARRAY['equity', 'debt', 'hybrid', 'index']::text[]
    ),

  scoring_version text NOT NULL DEFAULT 'v1.0',
  created_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT chk_ra_total_matches_sum CHECK (
    total_score = (
      horizon_score
      + goal_score
      + risk_tolerance_score
      + loss_tolerance_score
      + capacity_score
    )
  ),

  CONSTRAINT uq_ra_id_user UNIQUE (id, user_id)
);

CREATE INDEX idx_risk_assessments_user_created
ON public.risk_assessments (user_id, created_at DESC);

-- Validate ownership of optional risk assessment references.
CREATE OR REPLACE FUNCTION public.validate_risk_assessment_owner()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.risk_assessment_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.risk_assessments ra
      WHERE ra.id = NEW.risk_assessment_id
        AND ra.user_id = NEW.user_id
    ) THEN
      RAISE EXCEPTION
        'risk_assessment_id % does not belong to user_id %',
        NEW.risk_assessment_id,
        NEW.user_id;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ============================================================================
-- 3. FUND CATEGORIES
-- ============================================================================

CREATE TABLE public.fund_categories (
  id text PRIMARY KEY
    CONSTRAINT chk_fc_id
    CHECK (id IN ('equity', 'debt', 'hybrid', 'index')),

  name text NOT NULL,
  short_name text NOT NULL,
  asset_class text NOT NULL,

  risk_level text NOT NULL
    CONSTRAINT chk_fc_risk_level
    CHECK (
      risk_level IN (
        'Low to Moderate',
        'Moderate',
        'High',
        'Scheme-specific'
      )
    ),

  risk_score_range text NOT NULL,
  typical_horizon text NOT NULL,

  horizon_bucket text NOT NULL
    CONSTRAINT chk_fc_horizon_bucket
    CHECK (
      horizon_bucket IN (
        'short',
        'medium',
        'long',
        'scheme-specific'
      )
    ),

  benchmark_info text NOT NULL,
  liquidity text NOT NULL,
  role_in_portfolio text NOT NULL,

  advantages text[] NOT NULL DEFAULT ARRAY[]::text[],
  disadvantages text[] NOT NULL DEFAULT ARRAY[]::text[],
  key_risks text[] NOT NULL DEFAULT ARRAY[]::text[],

  ideal_for_tiers text[] NOT NULL DEFAULT ARRAY[]::text[]
    CONSTRAINT chk_fc_ideal_tiers
    CHECK (
      ideal_for_tiers <@
      ARRAY['Conservative', 'Moderate', 'Aggressive']::text[]
    ),

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER trg_fund_categories_updated_at
BEFORE UPDATE ON public.fund_categories
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ============================================================================
-- 4. MUTUAL FUNDS
-- ============================================================================

CREATE TABLE public.mutual_funds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  scheme_code text NOT NULL UNIQUE,
  isin text UNIQUE,
  scheme_name text NOT NULL,
  amc_name text NOT NULL,

  category_id text NOT NULL
    REFERENCES public.fund_categories(id)
    ON DELETE RESTRICT,

  sub_category text NOT NULL,

  plan_type text NOT NULL
    CONSTRAINT chk_mf_plan_type
    CHECK (plan_type IN ('Direct', 'Regular')),

  option_type text NOT NULL DEFAULT 'Growth'
    CONSTRAINT chk_mf_option_type
    CHECK (option_type IN ('Growth', 'IDCW')),

  benchmark_name text NOT NULL,

  currency text NOT NULL DEFAULT 'INR'
    CONSTRAINT chk_mf_currency
    CHECK (currency IN ('USD', 'INR')),

  inception_date date,
  is_active boolean NOT NULL DEFAULT true,

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_mutual_funds_category_active
ON public.mutual_funds (category_id, is_active);

CREATE INDEX idx_mutual_funds_plan_type
ON public.mutual_funds (plan_type);

CREATE TRIGGER trg_mutual_funds_updated_at
BEFORE UPDATE ON public.mutual_funds
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ============================================================================
-- 5. FUND SCHEME FACTS
-- ============================================================================

CREATE TABLE public.fund_scheme_facts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  fund_id uuid NOT NULL
    REFERENCES public.mutual_funds(id)
    ON DELETE CASCADE,

  riskometer_level text NOT NULL
    CONSTRAINT chk_fsf_riskometer
    CHECK (
      riskometer_level IN (
        'Low',
        'Low to Moderate',
        'Moderate',
        'Moderately High',
        'High',
        'Very High'
      )
    ),

  expense_ratio_pct numeric(5,4)
    CONSTRAINT chk_fsf_ter
    CHECK (
      expense_ratio_pct IS NULL
      OR (expense_ratio_pct >= 0 AND expense_ratio_pct <= 10)
    ),

  exit_load_text text,

  min_sip_amount numeric(12,2)
    CONSTRAINT chk_fsf_min_sip
    CHECK (min_sip_amount IS NULL OR min_sip_amount > 0),

  min_lumpsum_amount numeric(12,2)
    CONSTRAINT chk_fsf_min_lumpsum
    CHECK (min_lumpsum_amount IS NULL OR min_lumpsum_amount > 0),

  lock_in_months smallint NOT NULL DEFAULT 0
    CONSTRAINT chk_fsf_lock_in
    CHECK (lock_in_months >= 0),

  aum_crores numeric(14,2)
    CONSTRAINT chk_fsf_aum_crores
    CHECK (aum_crores IS NULL OR aum_crores >= 0),

  fund_manager_names text[] NOT NULL DEFAULT ARRAY[]::text[],
  factsheet_url text,

  source_name text NOT NULL,
  source_date date NOT NULL,
  imported_at timestamptz NOT NULL DEFAULT now(),
  methodology text NOT NULL,

  is_current boolean NOT NULL DEFAULT true,

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT uq_fsf_fund_source_date_provider
  UNIQUE (fund_id, source_date, source_name)
);

COMMENT ON COLUMN public.fund_scheme_facts.aum_crores IS
'Assets Under Management expressed in crores of INR (1 crore = 10,000,000 INR).';

CREATE UNIQUE INDEX uq_fsf_one_current_per_fund
ON public.fund_scheme_facts (fund_id)
WHERE is_current = true;

CREATE TRIGGER trg_fund_scheme_facts_updated_at
BEFORE UPDATE ON public.fund_scheme_facts
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ============================================================================
-- 6. FUND NAV HISTORY
-- One canonical NAV record per fund per date.
-- ============================================================================

CREATE TABLE public.fund_nav_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  fund_id uuid NOT NULL
    REFERENCES public.mutual_funds(id)
    ON DELETE CASCADE,

  nav_date date NOT NULL,

  nav_value numeric(14,4) NOT NULL
    CONSTRAINT chk_fnh_nav_positive
    CHECK (nav_value > 0),

  currency text NOT NULL DEFAULT 'INR'
    CONSTRAINT chk_fnh_currency
    CHECK (currency IN ('USD', 'INR')),

  source_name text NOT NULL,
  source_date date NOT NULL,
  imported_at timestamptz NOT NULL DEFAULT now(),
  methodology text NOT NULL,

  created_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT uq_fnh_fund_nav_date
  UNIQUE (fund_id, nav_date)
);

CREATE INDEX idx_fund_nav_history_fund_date_desc
ON public.fund_nav_history (fund_id, nav_date DESC);

-- ============================================================================
-- 7. FUND PERFORMANCE METRICS
-- Historical snapshots preserved by fund, date and calculation version.
-- ============================================================================

CREATE TABLE public.fund_performance_metrics (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  fund_id uuid NOT NULL
    REFERENCES public.mutual_funds(id)
    ON DELETE CASCADE,

  as_of_date date NOT NULL,
  calculation_version text NOT NULL DEFAULT 'v1.0',

  latest_nav numeric(14,4)
    CONSTRAINT chk_fpm_nav_positive
    CHECK (latest_nav IS NULL OR latest_nav > 0),

  cagr_1y numeric(7,4),
  cagr_3y numeric(7,4),
  cagr_5y numeric(7,4),

  volatility_std_dev numeric(7,4)
    CONSTRAINT chk_fpm_vol_nonneg
    CHECK (volatility_std_dev IS NULL OR volatility_std_dev >= 0),

  sharpe_ratio numeric(7,4),

  max_drawdown_pct numeric(7,4)
    CONSTRAINT chk_fpm_drawdown_range
    CHECK (
      max_drawdown_pct IS NULL
      OR (max_drawdown_pct >= -100 AND max_drawdown_pct <= 0)
    ),

  tracking_error_pct numeric(7,4)
    CONSTRAINT chk_fpm_tracking_error
    CHECK (tracking_error_pct IS NULL OR tracking_error_pct >= 0),

  alpha numeric(7,4),
  beta numeric(7,4),

  source_name text NOT NULL,
  source_date date NOT NULL,
  imported_at timestamptz NOT NULL DEFAULT now(),
  methodology text NOT NULL,

  created_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT uq_fpm_fund_date_version
  UNIQUE (fund_id, as_of_date, calculation_version),

  CONSTRAINT uq_fpm_id_fund
  UNIQUE (id, fund_id)
);

CREATE INDEX idx_fund_perf_metrics_fund_as_of_desc
ON public.fund_performance_metrics (
  fund_id,
  as_of_date DESC,
  calculation_version
);

-- ============================================================================
-- 8. SIP PLANS
-- ============================================================================

CREATE TABLE public.sip_plans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  user_id uuid NOT NULL
    REFERENCES auth.users(id)
    ON DELETE CASCADE,

  risk_assessment_id uuid
    REFERENCES public.risk_assessments(id)
    ON DELETE SET NULL,

  linked_fund_id uuid
    REFERENCES public.mutual_funds(id)
    ON DELETE SET NULL,

  plan_name text NOT NULL DEFAULT 'My SIP Plan',

  currency text NOT NULL DEFAULT 'INR'
    CONSTRAINT chk_sip_currency
    CHECK (currency IN ('USD', 'INR')),

  monthly_amount numeric(14,2) NOT NULL
    CONSTRAINT chk_sip_monthly_positive
    CHECK (monthly_amount > 0),

  tenure_years smallint NOT NULL
    CONSTRAINT chk_sip_tenure
    CHECK (tenure_years BETWEEN 1 AND 50),

  assumed_annual_rate numeric(5,2) NOT NULL
    CONSTRAINT chk_sip_rate
    CHECK (assumed_annual_rate >= 0 AND assumed_annual_rate <= 50),

  projected_invested numeric(16,2) NOT NULL
    CONSTRAINT chk_sip_proj_invested
    CHECK (projected_invested >= 0),

  projected_total numeric(16,2) NOT NULL
    CONSTRAINT chk_sip_proj_total
    CHECK (projected_total >= 0),

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_sip_plans_user_created
ON public.sip_plans (user_id, created_at DESC);

CREATE TRIGGER trg_sip_plans_updated_at
BEFORE UPDATE ON public.sip_plans
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_sip_plans_validate_assessment_owner
BEFORE INSERT OR UPDATE ON public.sip_plans
FOR EACH ROW
EXECUTE FUNCTION public.validate_risk_assessment_owner();

-- ============================================================================
-- 9. RECOMMENDATION RUNS
-- ============================================================================

CREATE TABLE public.recommendation_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  user_id uuid NOT NULL
    REFERENCES auth.users(id)
    ON DELETE CASCADE,

  risk_assessment_id uuid NOT NULL,

  preferred_plan_type text NOT NULL DEFAULT 'Direct'
    CONSTRAINT chk_rr_plan_type
    CHECK (preferred_plan_type IN ('Direct', 'Regular')),

  target_horizon_years smallint
    CONSTRAINT chk_rr_horizon
    CHECK (
      target_horizon_years IS NULL
      OR target_horizon_years BETWEEN 1 AND 50
    ),

  target_monthly_sip numeric(14,2)
    CONSTRAINT chk_rr_monthly_sip
    CHECK (target_monthly_sip IS NULL OR target_monthly_sip > 0),

  applied_filters jsonb NOT NULL DEFAULT '{}'::jsonb,
  engine_version text NOT NULL DEFAULT 'v1.0',
  created_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT fk_rr_assessment_same_user
  FOREIGN KEY (risk_assessment_id, user_id)
  REFERENCES public.risk_assessments (id, user_id)
  ON DELETE RESTRICT
);

CREATE INDEX idx_recommendation_runs_user_created
ON public.recommendation_runs (user_id, created_at DESC);

CREATE INDEX idx_recommendation_runs_assessment
ON public.recommendation_runs (risk_assessment_id);

-- ============================================================================
-- 10. RECOMMENDATION RUN ITEMS
-- ============================================================================

CREATE TABLE public.recommendation_run_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  run_id uuid NOT NULL
    REFERENCES public.recommendation_runs(id)
    ON DELETE CASCADE,

  fund_id uuid NOT NULL
    REFERENCES public.mutual_funds(id)
    ON DELETE RESTRICT,

  performance_snapshot_id uuid,

  rank_position smallint NOT NULL
    CONSTRAINT chk_rri_rank
    CHECK (rank_position >= 1),

  match_score numeric(5,2) NOT NULL
    CONSTRAINT chk_rri_match_score
    CHECK (match_score >= 0 AND match_score <= 100),

  suggested_allocation_pct numeric(5,2)
    CONSTRAINT chk_rri_alloc_pct
    CHECK (
      suggested_allocation_pct IS NULL
      OR (suggested_allocation_pct >= 0 AND suggested_allocation_pct <= 100)
    ),

  rationale text NOT NULL,
  matched_criteria text[] NOT NULL DEFAULT ARRAY[]::text[],
  created_at timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT uq_rri_run_rank
  UNIQUE (run_id, rank_position),

  CONSTRAINT uq_rri_run_fund
  UNIQUE (run_id, fund_id),

  CONSTRAINT fk_rri_snapshot_matches_fund
  FOREIGN KEY (performance_snapshot_id, fund_id)
  REFERENCES public.fund_performance_metrics (id, fund_id)
  ON DELETE RESTRICT
);

CREATE INDEX idx_recommendation_run_items_run
ON public.recommendation_run_items (run_id, rank_position);

CREATE INDEX idx_recommendation_run_items_fund
ON public.recommendation_run_items (fund_id);

-- ============================================================================
-- 11. ASSISTANT CONVERSATIONS
-- ============================================================================

CREATE TABLE public.assistant_conversations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  user_id uuid NOT NULL
    REFERENCES auth.users(id)
    ON DELETE CASCADE,

  risk_assessment_id uuid
    REFERENCES public.risk_assessments(id)
    ON DELETE SET NULL,

  title text NOT NULL DEFAULT 'Mutual Fund Research Chat',

  compared_category_ids text[] NOT NULL DEFAULT ARRAY[]::text[]
    CONSTRAINT chk_ac_compared_cats
    CHECK (
      compared_category_ids <@
      ARRAY['equity', 'debt', 'hybrid', 'index']::text[]
    ),

  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_assistant_conversations_user_updated
ON public.assistant_conversations (user_id, updated_at DESC);

CREATE TRIGGER trg_assistant_conversations_updated_at
BEFORE UPDATE ON public.assistant_conversations
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_assistant_conversations_validate_assessment_owner
BEFORE INSERT OR UPDATE ON public.assistant_conversations
FOR EACH ROW
EXECUTE FUNCTION public.validate_risk_assessment_owner();

-- ============================================================================
-- 12. ASSISTANT MESSAGES
-- ============================================================================

CREATE TABLE public.assistant_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

  conversation_id uuid NOT NULL
    REFERENCES public.assistant_conversations(id)
    ON DELETE CASCADE,

  role text NOT NULL
    CONSTRAINT chk_am_role
    CHECK (role IN ('user', 'assistant', 'system')),

  content text NOT NULL,

  cited_fund_ids uuid[] NOT NULL DEFAULT ARRAY[]::uuid[],
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_assistant_messages_conversation_created
ON public.assistant_messages (conversation_id, created_at ASC);

-- ============================================================================
-- 13. ENABLE ROW LEVEL SECURITY
-- ============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.risk_assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sip_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fund_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mutual_funds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fund_scheme_facts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fund_nav_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fund_performance_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recommendation_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recommendation_run_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assistant_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assistant_messages ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- 14. EXPLICIT TABLE PRIVILEGES
-- ============================================================================

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Start with no browser access to personal tables.
REVOKE ALL ON public.profiles FROM anon, authenticated;
REVOKE ALL ON public.risk_assessments FROM anon, authenticated;
REVOKE ALL ON public.sip_plans FROM anon, authenticated;
REVOKE ALL ON public.recommendation_runs FROM anon, authenticated;
REVOKE ALL ON public.recommendation_run_items FROM anon, authenticated;
REVOKE ALL ON public.assistant_conversations FROM anon, authenticated;
REVOKE ALL ON public.assistant_messages FROM anon, authenticated;

-- Profiles
GRANT SELECT, INSERT, UPDATE
ON public.profiles TO authenticated;

-- Risk assessments
GRANT SELECT, INSERT, DELETE
ON public.risk_assessments TO authenticated;

-- SIP plans
GRANT SELECT, INSERT, UPDATE, DELETE
ON public.sip_plans TO authenticated;

-- Recommendation history
GRANT SELECT, DELETE
ON public.recommendation_runs TO authenticated;

GRANT SELECT
ON public.recommendation_run_items TO authenticated;

-- Assistant conversations
GRANT SELECT, INSERT, UPDATE, DELETE
ON public.assistant_conversations TO authenticated;

-- Assistant messages
GRANT SELECT, INSERT, DELETE
ON public.assistant_messages TO authenticated;

-- Trusted backend service access.
GRANT ALL ON public.profiles TO service_role;
GRANT ALL ON public.risk_assessments TO service_role;
GRANT ALL ON public.sip_plans TO service_role;
GRANT ALL ON public.fund_categories TO service_role;
GRANT ALL ON public.mutual_funds TO service_role;
GRANT ALL ON public.fund_scheme_facts TO service_role;
GRANT ALL ON public.fund_nav_history TO service_role;
GRANT ALL ON public.fund_performance_metrics TO service_role;
GRANT ALL ON public.recommendation_runs TO service_role;
GRANT ALL ON public.recommendation_run_items TO service_role;
GRANT ALL ON public.assistant_conversations TO service_role;
GRANT ALL ON public.assistant_messages TO service_role;

-- Public catalogue: browser clients may only read.
REVOKE ALL ON public.fund_categories FROM anon, authenticated;
REVOKE ALL ON public.mutual_funds FROM anon, authenticated;
REVOKE ALL ON public.fund_scheme_facts FROM anon, authenticated;
REVOKE ALL ON public.fund_nav_history FROM anon, authenticated;
REVOKE ALL ON public.fund_performance_metrics FROM anon, authenticated;

GRANT SELECT ON public.fund_categories TO anon, authenticated;
GRANT SELECT ON public.mutual_funds TO anon, authenticated;
GRANT SELECT ON public.fund_scheme_facts TO anon, authenticated;
GRANT SELECT ON public.fund_nav_history TO anon, authenticated;
GRANT SELECT ON public.fund_performance_metrics TO anon, authenticated;

-- ============================================================================
-- 15. PUBLIC CATALOGUE RLS POLICIES
-- ============================================================================

CREATE POLICY "Public read access to fund categories"
ON public.fund_categories
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY "Public read access to mutual funds"
ON public.mutual_funds
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY "Public read access to fund scheme facts"
ON public.fund_scheme_facts
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY "Public read access to fund NAV history"
ON public.fund_nav_history
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY "Public read access to fund performance metrics"
ON public.fund_performance_metrics
FOR SELECT
TO anon, authenticated
USING (true);

-- ============================================================================
-- 16. PROFILES RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view own profile"
ON public.profiles
FOR SELECT
TO authenticated
USING (auth.uid() = id);

CREATE POLICY "Users can insert own profile"
ON public.profiles
FOR INSERT
TO authenticated
WITH CHECK (auth.uid() = id);

CREATE POLICY "Users can update own profile"
ON public.profiles
FOR UPDATE
TO authenticated
USING (auth.uid() = id)
WITH CHECK (auth.uid() = id);

-- ============================================================================
-- 17. RISK ASSESSMENTS RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view own risk assessments"
ON public.risk_assessments
FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

CREATE POLICY "Users can insert own risk assessments"
ON public.risk_assessments
FOR INSERT
TO authenticated
WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can delete own risk assessments"
ON public.risk_assessments
FOR DELETE
TO authenticated
USING (auth.uid() = user_id);

-- ============================================================================
-- 18. SIP PLANS RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view own sip plans"
ON public.sip_plans
FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

CREATE POLICY "Users can insert own sip plans"
ON public.sip_plans
FOR INSERT
TO authenticated
WITH CHECK (
  auth.uid() = user_id
  AND (
    risk_assessment_id IS NULL
    OR EXISTS (
      SELECT 1
      FROM public.risk_assessments ra
      WHERE ra.id = risk_assessment_id
        AND ra.user_id = auth.uid()
    )
  )
);

CREATE POLICY "Users can update own sip plans"
ON public.sip_plans
FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (
  auth.uid() = user_id
  AND (
    risk_assessment_id IS NULL
    OR EXISTS (
      SELECT 1
      FROM public.risk_assessments ra
      WHERE ra.id = risk_assessment_id
        AND ra.user_id = auth.uid()
    )
  )
);

CREATE POLICY "Users can delete own sip plans"
ON public.sip_plans
FOR DELETE
TO authenticated
USING (auth.uid() = user_id);

-- ============================================================================
-- 19. RECOMMENDATION RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view own recommendation runs"
ON public.recommendation_runs
FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

CREATE POLICY "Users can delete own recommendation runs"
ON public.recommendation_runs
FOR DELETE
TO authenticated
USING (auth.uid() = user_id);

CREATE POLICY "Users can view items of own recommendation runs"
ON public.recommendation_run_items
FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.recommendation_runs rr
    WHERE rr.id = recommendation_run_items.run_id
      AND rr.user_id = auth.uid()
  )
);

-- ============================================================================
-- 20. ASSISTANT CONVERSATION RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view own conversations"
ON public.assistant_conversations
FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

CREATE POLICY "Users can insert own conversations"
ON public.assistant_conversations
FOR INSERT
TO authenticated
WITH CHECK (
  auth.uid() = user_id
  AND (
    risk_assessment_id IS NULL
    OR EXISTS (
      SELECT 1
      FROM public.risk_assessments ra
      WHERE ra.id = risk_assessment_id
        AND ra.user_id = auth.uid()
    )
  )
);

CREATE POLICY "Users can update own conversations"
ON public.assistant_conversations
FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (
  auth.uid() = user_id
  AND (
    risk_assessment_id IS NULL
    OR EXISTS (
      SELECT 1
      FROM public.risk_assessments ra
      WHERE ra.id = risk_assessment_id
        AND ra.user_id = auth.uid()
    )
  )
);

CREATE POLICY "Users can delete own conversations"
ON public.assistant_conversations
FOR DELETE
TO authenticated
USING (auth.uid() = user_id);

-- ============================================================================
-- 21. ASSISTANT MESSAGE RLS POLICIES
-- ============================================================================

CREATE POLICY "Users can view messages in own conversations"
ON public.assistant_messages
FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.assistant_conversations ac
    WHERE ac.id = assistant_messages.conversation_id
      AND ac.user_id = auth.uid()
  )
);

CREATE POLICY "Users can insert user messages into own conversations"
ON public.assistant_messages
FOR INSERT
TO authenticated
WITH CHECK (
  role = 'user'
  AND EXISTS (
    SELECT 1
    FROM public.assistant_conversations ac
    WHERE ac.id = assistant_messages.conversation_id
      AND ac.user_id = auth.uid()
  )
);

CREATE POLICY "Users can delete messages in own conversations"
ON public.assistant_messages
FOR DELETE
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.assistant_conversations ac
    WHERE ac.id = assistant_messages.conversation_id
      AND ac.user_id = auth.uid()
  )
);

-- ============================================================================
-- 22. RESTRICT DIRECT EXECUTION OF TRIGGER HELPER FUNCTIONS
-- Triggers continue to invoke these functions.
-- ============================================================================

REVOKE ALL ON FUNCTION public.set_updated_at()
FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.validate_risk_assessment_owner()
FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- END OF MIGRATION 001
-- ============================================================================
