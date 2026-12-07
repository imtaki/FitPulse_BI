const fs = require('fs');
const { createHash } = require('crypto');
const env = process.env;
const collection = db.getSiblingDB(env.MONGO_DB).raw_food_responses;
const batch = NumberLong(env.FITPULSE_FOOD_BATCH);

function csv(values) {
  return values.map(value => '"' + String(value).replaceAll('"', '""') + '"').join(',');
}

if (env.FITPULSE_FOOD_EXPORT === '1') {
  for (const doc of collection.find({ batch_id: batch, valid: true }).sort({ page: 1 })) {
    print(csv([doc._id, env.FITPULSE_FOOD_BATCH, doc.request_hash, doc.page, doc.http_status,
      doc.category, doc.response_json, doc.fetched_at.toISOString()]));
  }
} else {
  const page = Number(env.FITPULSE_FOOD_PAGE);
  const category = env.FITPULSE_FOOD_CATEGORY;
  const status = Number(env.FITPULSE_FOOD_STATUS);
  const body = fs.readFileSync(env.FITPULSE_FOOD_BODY, 'utf8');
  let payload;
  if (status === 200) {
    try { payload = JSON.parse(body); } catch { /* Preserve malformed successful responses for diagnosis. */ }
  }
  const valid = Array.isArray(payload?.foods) && payload.currentPage === page
    && Number.isSafeInteger(payload.totalPages) && payload.totalPages >= 0;
  const hash = createHash('sha256')
    .update(JSON.stringify([env.FITPULSE_FOOD_BATCH, env.FITPULSE_FOOD_MODE, category, page]))
    .digest('hex');
  collection.replaceOne({ _id: hash }, {
    _id: hash, batch_id: batch, source: 'usda_fdc', category, page, request_hash: hash,
    http_status: status, valid, fetched_at: new Date(), response_json: status === 200 ? body : null,
  }, { upsert: true });
  if (!valid) quit(1);
  const more = payload.foods.length > 0 && page < payload.totalPages ? 'yes' : 'no';
  print([more, payload.foods.length, hash].join(' '));
}
