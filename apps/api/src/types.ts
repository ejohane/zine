export interface Env {
  /** Optional deployment-time usage policy. */
  USAGE_LIMITS_JSON?: string;
  /** Internal request marker; never caller-controlled or a deployed binding. */
  OPERATION_USAGE_OWNER?: string;
  OPERATION_EPOCH?: { owner: string; generation: number };
  RELEASE_SHA?: string;
  DEPLOYMENT?: WorkerVersionMetadata;
  DB: D1Database;
  ARTIFACTS: R2Bucket;
  JOBS: Queue<{ jobId: string }>;
  VECTORS?: VectorizeIndex;
  /** Workers Analytics Engine dataset for request, job and cron metrics (src/metrics.ts). */
  METRICS?: AnalyticsEngineDataset;
  AI?: Ai;
  ENVIRONMENT: string;
  AUTH_ISSUER: string;
  AUTH_AUDIENCE: string;
  AUTH_JWKS_URL?: string;
  AUTH_AUTHORIZED_PARTIES?: string;
  /** "true" lets Clerk session tokens with no `azp` (the native iOS app's) through. */
  AUTH_ALLOW_NATIVE_SESSIONS?: string;
  CLERK_PUBLISHABLE_KEY?: string;
  /** Canonical MCP resource (…/mcp). Set to let MCP clients sign in with Clerk OAuth. */
  MCP_RESOURCE?: string;
  /** Clerk backend key; only needed to verify opaque (oat_) OAuth access tokens. */
  CLERK_SECRET_KEY?: string;
  ALLOWED_ORIGINS: string;
  /** APNs key (.p8 text), its key id, the team id and the app's bundle id (src/push.ts). */
  APNS_KEY?: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_TOPIC?: string;
  /** Shared secret Cloudflare sends as `cf-webhook-auth` with monitor alerts (src/operations.ts). */
  CLOUDFLARE_ALERT_SECRET?: string;
  /** The account that receives service-wide alerts, such as Cloudflare monitors. */
  OPS_ALERT_OWNER?: string;
  /** Comma-separated owner ids who see usage across accounts (src/admin.ts). */
  ADMIN_OWNERS?: string;
  /** "on" adds item titles to the admin content view (src/admin-content.ts); anything else hides them. */
  ADMIN_ITEM_TITLES?: string;
  EMBEDDING_MODEL: string;
  CREDENTIAL_KEY?: string;
  YOUTUBE_API_KEY?: string;
  /** The app's own Claude key, for resolving who is behind each source (People). */
  ANTHROPIC_API_KEY?: string;
  /** Overrides the model that resolves sources (default claude-sonnet-5-5). */
  PEOPLE_MODEL?: string;
  /** Overrides the model that builds daily Home editions (default claude-sonnet-5-5). */
  HOME_EDITION_MODEL?: string;
  /** "off" stops the server's daily Home editions (src/home-daily.ts). */
  HOME_DAILY_MODE?: string;
  /** Owners whose edition something else builds (comma separated), e.g. a scheduled agent. */
  HOME_DAILY_EXCLUDE?: string;
  /** The UTC hour from which a day's edition is built (default 10). */
  HOME_DAILY_HOUR_UTC?: string;
  /** Editions the server may build in any UTC day, across every owner (default 40). */
  HOME_DAILY_PER_DAY?: string;
  /** Web-search socials lookups allowed in any 24 hours (default 60). */
  PEOPLE_LOOKUPS_PER_DAY?: string;
  /** Podcast Index keys for the appearance finder (optional; src/people-appearances.ts). */
  PODCAST_INDEX_KEY?: string;
  PODCAST_INDEX_SECRET?: string;
  /** Zine's Google OAuth client (the native app's iOS client id); a secret only for a web client. */
  GOOGLE_CLIENT_ID?: string;
  GOOGLE_CLIENT_SECRET?: string;
  SPOTIFY_CLIENT_ID?: string;
  SPOTIFY_CLIENT_SECRET?: string;
  X_BEARER_TOKEN?: string;
  X_CLIENT_ID?: string;
  X_CLIENT_SECRET?: string;
  /** Token (`x-archive:read`) for the X archive that Erik's browser collector fills (src/people-x.ts). */
  X_ARCHIVE_TOKEN?: string;
  /** Comma-separated owner ids shown people's X posts from the archive (src/people-x.ts). */
  X_POSTS_OWNERS?: string;
  /** Previous app's database. Read-only by convention: only src/legacy-sync.ts uses it, with SELECTs. */
  LEGACY_DB?: D1Database;
  LEGACY_SYNC_OWNER?: string;
  /** 'apply' lets cron and POST /v1/ops/legacy-sync write; anything else allows dry runs only. */
  LEGACY_SYNC_MODE?: string;
  /** Comma-separated previous-app providers whose inbox arrivals are copied. Default GMAIL,X. */
  LEGACY_SYNC_INBOX_PROVIDERS?: string;
}

export interface Principal {
  userId: string;
  contributor: string;
  tokenId?: string;
  scopes?: string[];
}

export type AppEnv = {
  Bindings: Env;
  Variables: { principal: Principal; requestId: string };
};

export interface PersonalRow {
  id: string;
  owner_id: string;
  content_id: string;
  status: 'received' | 'saved' | 'dismissed' | 'deleted';
  archived: number;
  created_at: string;
  ingested_at: string | null;
  saved_at: string | null;
  updated_at: string;
  revision: number;
  generation: number;
  content_type: string | null;
  decision_at: string | null;
  decision_origin: 'explicit' | 'automatic';
}

export type SqlValue = string | number | null;
