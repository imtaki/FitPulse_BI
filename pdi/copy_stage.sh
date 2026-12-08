# The source headers were validated against the checked-in contracts by stage_parameters.sh.
for i in "${!stage_tables[@]}"; do
  table="${stage_tables[i]}"
  columns="$("${psql_run[@]}" -c "SELECT string_agg(quote_ident(attname), ',' ORDER BY attnum)
    FROM pg_attribute WHERE attrelid = 'stage.$table'::regclass AND attnum > 0 AND NOT attisdropped
      AND attname NOT IN ('stage_id','batch_id','run_id','source_period','source_file','content_hash','ingested_at')")"
  period_column= period_value=
  if [[ -n "$stage_period" ]]; then
    period_column=",source_period"
    period_value=",:'period'"
  fi
  source_file="${stage_files[i]}"
  line_ending=$'\n'
  # PostgreSQL expects the COPY terminator to match the CSV's line endings.
  if [[ "$(head -n 1 "$source_file")" == *$'\r' ]]; then
    line_ending=$'\r\n'
  fi
  {
    printf 'BEGIN;\nCREATE TEMP TABLE input AS SELECT %s FROM stage.%s WITH NO DATA;\n' "$columns" "$table"
    printf '%s\n' '\copy input FROM STDIN WITH (FORMAT csv, HEADER true)'
    cat "$source_file"
    if [[ "$(tail -c 1 "$source_file"; printf x)" != $'\nx' ]]; then printf '%s' "$line_ending"; fi
    printf '%s%s' '\.' "$line_ending"
    cat <<SQL
DELETE FROM stage.$table WHERE batch_id = :batch ${period_column:+AND source_period = :'period'};
INSERT INTO stage.$table (batch_id,run_id,source_file,content_hash$period_column,$columns)
SELECT :batch,:'run',:'source',:'hash'$period_value,$columns FROM input;
COMMIT;
SQL
  } | "${psql_run[@]}" -q -v batch="$batch" -v run="$run_id" -v period="$stage_period" \
    -v source="${stage_files[i]}" -v hash="${stage_hashes[i]}"
done
record_stage 0
