/**
 * Demo object names and the feature catalog. Names are overridable by environment so the
 * same app can point at another account or database.
 */

export const DB = process.env.FRAUD_OFS_DB ?? 'FRAUD_OFS_DEMO_DB';
export const FS_SCHEMA = 'FEATURE_STORE';
export const ML_SCHEMA = 'ML_PIPELINE';
export const SOURCE_SCHEMA = 'SOURCE_DATA';
export const WAREHOUSE = process.env.FRAUD_OFS_WH ?? 'FRAUD_OFS_WH';

export const MODEL = 'FRAUD_OFS_MODEL';
export const GATEWAY = 'FRAUD_OFS_GATEWAY';
export const SERVICES = { V1: 'FRAUD_OFS_SVC_V1', V2: 'FRAUD_OFS_SVC_V2' } as const;
export const GATEWAY_MONITOR = 'FRAUD_OFS_GATEWAY_MONITOR';
export const STREAM_SOURCE = 'TXN_EVENTS';

export const FQ_ML = `${DB}.${ML_SCHEMA}`;
export const FQ_FS = `${DB}.${FS_SCHEMA}`;
export const GROUND_TRUTH = `${FQ_ML}.FRAUD_GROUND_TRUTH`;

export type ViewKey = 'CUSTOMER_PROFILE_FEATURES' | 'CUSTOMER_TXN_AGG' | 'TXN_STREAM_VELOCITY' | 'TXN_STREAM_AGG';

export interface ViewInfo {
  name: ViewKey;
  version: string;
  kind: string;
  freshness: string;
  /** Columns shown in the UI, in display order. */
  show: string[];
}

export const VIEWS: ViewInfo[] = [
  {
    name: 'CUSTOMER_PROFILE_FEATURES',
    version: 'V1',
    kind: 'Batch',
    freshness: 'daily',
    show: ['ACCOUNT_AGE_DAYS', 'CREDIT_SCORE', 'AVG_TRANSACTION_AMOUNT', 'NUM_PREVIOUS_FRAUD_REPORTS'],
  },
  {
    name: 'CUSTOMER_TXN_AGG',
    version: 'V1',
    kind: 'Tiled aggregates',
    freshness: '~2 min',
    show: ['TXN_COUNT_24H', 'AVG_TXN_AMT_24H', 'MAX_TXN_AMT_7D', 'INTL_RATIO_7D', 'CARD_PRESENT_RATIO_7D'],
  },
  {
    name: 'TXN_STREAM_AGG',
    version: 'V1',
    kind: 'Stream, continuous',
    freshness: 'every event',
    show: ['RT_TXN_COUNT_10M', 'RT_TXN_COUNT_1H', 'RT_SUM_TXN_AMT_1H', 'RT_MAX_TXN_AMT_1H'],
  },
  {
    name: 'TXN_STREAM_VELOCITY',
    version: 'V1',
    kind: 'Stream, latest event',
    freshness: 'every event',
    show: ['TRANSACTION_AMOUNT', 'RISK_SCORE'],
  },
];

/** Values describing the transaction being scored (sent by the caller, not looked up). */
export const REQUEST_FEATURES = [
  'TRANSACTION_AMOUNT',
  'TRANSACTION_HOUR',
  'TRANSACTION_DAY_OF_WEEK',
  'IS_WEEKEND',
  'CARD_PRESENT',
  'IS_INTERNATIONAL',
];

export interface Txn {
  amount: number;
  hour: number;
  cardPresent: boolean;
  international: boolean;
}

export type Decision = 'APPROVE' | 'REVIEW' | 'DECLINE';

export interface Thresholds {
  review: number;
  decline: number;
}

export function decide(p: number, t: Thresholds): Decision {
  if (p >= t.decline) return 'DECLINE';
  return p >= t.review ? 'REVIEW' : 'APPROVE';
}
