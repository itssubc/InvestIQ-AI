
-- ============================================================================
-- InvestIQ AI — Seed Educational Fund Categories
-- Migration: 002_seed_fund_categories.sql
-- ============================================================================

INSERT INTO public.fund_categories (
  id, name, short_name, asset_class, risk_level, risk_score_range,
  typical_horizon, horizon_bucket, benchmark_info, liquidity,
  role_in_portfolio, advantages, disadvantages, key_risks, ideal_for_tiers
)
VALUES
(
  'equity',
  'Equity Mutual Funds',
  'Equity',
  'Stocks & Equity-Related Instruments',
  'High',
  'Educational guidance only: broadly high market volatility across cycles. The individual scheme latest SEBI Riskometer is authoritative.',
  'Scheme-specific (typically 5+ years for long-term equity cycles)',
  'long',
  'Illustrative examples only (such as Nifty 500 TRI or BSE 500 TRI). The actual benchmark must come from each individual scheme verified factsheet.',
  'Open-ended or lock-in depending on scheme type (e.g., ELSS). Redemption processing, settlement timelines, and exit loads are scheme-specific.',
  'Long-term growth-oriented equity building block',
  ARRAY[
    'Long-term potential to outpace inflation across full market cycles',
    'Professional portfolio management and research across market capitalizations or sectors',
    'Built-in diversification across multiple companies within a single scheme'
  ],
  ARRAY[
    'Typically carries higher ongoing expenses in active funds compared to passive index funds',
    'Active strategy may underperform its benchmark over certain periods',
    'Generally unsuitable for money needed in the near term due to equity swings'
  ],
  ARRAY[
    'Market and equity drawdown risk during market downturns',
    'Investment-style, sector, or market-cap concentration risk',
    'Sequence-of-returns risk when redeeming during a market decline'
  ],
  ARRAY['Aggressive']
),
(
  'debt',
  'Debt Mutual Funds',
  'Debt',
  'Fixed-Income & Money-Market Securities',
  'Scheme-specific',
  'Educational guidance only: varies by duration and credit quality (from overnight/liquid to long-duration/credit-risk funds). The individual scheme latest SEBI Riskometer is authoritative.',
  'Scheme-specific (typically short to medium term, depending on portfolio duration)',
  'scheme-specific',
  'Illustrative examples only (such as CRISIL Short Duration Debt Index or Nifty Liquid Index). The actual benchmark must come from each individual scheme verified factsheet.',
  'Redemption terms, cut-off timings, settlement timelines, and applicable exit loads are scheme-specific.',
  'Capital stability focus, liquidity management & portfolio ballast',
  ARRAY[
    'Typically exhibits lower short-term price volatility than pure equity categories',
    'Wide range of duration profiles for matching near- to medium-term goals',
    'Can help stabilize overall portfolio swings alongside growth assets'
  ],
  ARRAY[
    'Lower long-term wealth compounding potential than equity-oriented categories',
    'Post-tax returns may lag inflation over extended holding periods',
    'Longer-duration debt schemes can still experience noticeable NAV swings when interest rates change'
  ],
  ARRAY[
    'Interest-rate and duration risk (bond values tend to fall when interest rates rise)',
    'Credit or issuer default risk depending on underlying bond ratings',
    'Liquidity risk in thinly traded or lower-rated debt segments'
  ],
  ARRAY['Conservative', 'Moderate']
),
(
  'hybrid',
  'Hybrid Mutual Funds',
  'Hybrid',
  'Multi-Asset Blend (Equity, Debt & Permitted Instruments)',
  'Scheme-specific',
  'Educational guidance only: risk is scheme-specific and varies widely across hybrid subcategories. The individual scheme latest SEBI Riskometer is authoritative.',
  'Scheme-specific (varies from short-to-medium horizons in arbitrage/conservative hybrid to 5+ years in equity-oriented hybrid schemes)',
  'scheme-specific',
  'Illustrative example only (such as CRISIL Hybrid 35+65 Aggressive Index). The actual benchmark must come from each individual scheme verified factsheet.',
  'Redemption processing, settlement timelines, and exit loads are scheme-specific.',
  'Balanced multi-asset diversification & built-in rebalancing',
  ARRAY[
    'Combines multiple asset classes such as equity and debt inside one scheme',
    'Internal rebalancing helps maintain target asset exposure without manual switching',
    'Can offer smoother volatility than pure equity schemes depending on allocation mix'
  ],
  ARRAY[
    'Equity-heavy or debt-heavy behavior varies substantially across hybrid subcategories',
    'May trail pure equity categories during sustained equity bull markets',
    'Expense structure may exceed holding separate passive index and debt schemes directly'
  ],
  ARRAY[
    'Combined equity market risk and fixed-income interest-rate or credit risk',
    'Dynamic asset-allocation model or rebalancing timing risk',
    'Taxation treatment depends on the scheme equity allocation rules'
  ],
  ARRAY['Conservative', 'Moderate', 'Aggressive']
),
(
  'index',
  'Index Mutual Funds',
  'Index',
  'Passive Index-Tracking (Equity or Debt Indices)',
  'Scheme-specific',
  'Educational guidance only: risk is scheme-specific because index funds may track equity indices or debt/target-maturity indices. The individual scheme latest SEBI Riskometer is authoritative.',
  'Scheme-specific (depends on whether the underlying index tracks short/medium debt or long-term equity)',
  'scheme-specific',
  'Illustrative examples only (equity index: Nifty 50 TRI; debt index: Nifty BHARAT Bond or Nifty SDL Index). The actual benchmark must come from each individual scheme verified factsheet.',
  'Open-ended redemption terms, settlement timelines, exit loads or maturity features are scheme-specific.',
  'Rules-based, low-cost passive exposure mirroring a target equity or debt index',
  ARRAY[
    'Transparent, rules-based portfolio mirroring a published equity or debt index',
    'Typically lower ongoing expense structure than actively managed funds in the same asset class',
    'Eliminates active fund-manager stock or bond selection discretion'
  ],
  ARRAY[
    'Tracks index declines in full without active defensive cash allocation',
    'Does not aim to beat its underlying benchmark index',
    'Can carry concentration risk in the largest constituents or issuers of the tracked index'
  ],
  ARRAY[
    'Underlying market risk: equity drawdown risk for equity indices, or interest-rate and issuer risk for debt indices',
    'Tracking error and tracking difference relative to the benchmark index',
    'Index constituent or sector concentration risk'
  ],
  ARRAY['Conservative', 'Moderate', 'Aggressive']
)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  short_name = EXCLUDED.short_name,
  asset_class = EXCLUDED.asset_class,
  risk_level = EXCLUDED.risk_level,
  risk_score_range = EXCLUDED.risk_score_range,
  typical_horizon = EXCLUDED.typical_horizon,
  horizon_bucket = EXCLUDED.horizon_bucket,
  benchmark_info = EXCLUDED.benchmark_info,
  liquidity = EXCLUDED.liquidity,
  role_in_portfolio = EXCLUDED.role_in_portfolio,
  advantages = EXCLUDED.advantages,
  disadvantages = EXCLUDED.disadvantages,
  key_risks = EXCLUDED.key_risks,
  ideal_for_tiers = EXCLUDED.ideal_for_tiers;
