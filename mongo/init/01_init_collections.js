// FP-012: MongoDB raw API response & request audit collections, indexes, and least-privilege reader

const dbName = process.env.MONGO_DB || "fitpulse";
const appDb = db.getSiblingDB(dbName);

appDb.createCollection("raw_food_responses");
appDb.createCollection("api_request_audit");

// Prevent duplicate raw payloads for the same source/page/request_hash
appDb.raw_food_responses.createIndex(
  { source: 1, page: 1, request_hash: 1 },
  { unique: true, name: "ux_raw_food_source_page_hash" }
);

appDb.raw_food_responses.createIndex(
  { run_id: 1, source: 1, category: 1, fetched_at: -1 },
  { name: "ix_raw_food_run_source_cat" }
);

appDb.api_request_audit.createIndex(
  { run_id: 1, source: 1, status: 1, fetched_at: -1 },
  { name: "ix_api_audit_run_source_status" }
);

appDb.api_request_audit.createIndex(
  { request_hash: 1 },
  { name: "ix_api_audit_request_hash" }
);

// Least-privilege read-only role for inspection/flattening without delete/update rights
const readerUser = process.env.MONGO_READER_USER || "fitpulse_reader";
const readerPass = process.env.MONGO_READER_PASSWORD || "change-me-for-local-use";

if (!appDb.getUser(readerUser)) {
  appDb.createUser({
    user: readerUser,
    pwd: readerPass,
    roles: [{ role: "read", db: dbName }]
  });
}
