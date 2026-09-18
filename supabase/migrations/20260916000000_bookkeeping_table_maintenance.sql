-- ============================================================================
-- Keep the two junk tables that dominate this database from growing back.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. pg_net response log: keep it from re-bloating.
--
--    net._http_response reached 260 MB holding 729 live rows because autovacuum
--    never fires on it -- its stats report n_dead_tup = 0, the one condition
--    under which a vacuum is never scheduled. age(relfrozenxid) hit 832,618
--    against 308 on its sibling net.http_request_queue. Supabase's performance
--    advisor flagged it independently as excessive bloat.
--
--    Plain VACUUM, not FULL: no exclusive lock, never blocks pg_net's worker.
--    Hourly, because the table's natural steady state is only ~2 MB (2,881
--    requests/day against pg_net.ttl = 6 hours) and a day of accumulation
--    between runs is enough for the sweeper's cost to start climbing again.
-- ---------------------------------------------------------------------------
select cron.schedule(
  'vacuum-pg-net-responses',
  '20 * * * *',
  $$ VACUUM (ANALYZE) net._http_response; $$
);

-- ---------------------------------------------------------------------------
-- 2. pg_cron run history: 30-day retention swept weekly -> 14-day swept daily.
--
--    job_run_details is the largest object in the database: 65 MB across
--    95,496 rows, 85% of total database size. pg_cron writes 1 INSERT plus 4
--    UPDATEs per job run and stores the full command text in each row, and two
--    jobs fire every minute, so it grows ~2,880 rows/day. 14 days is ~40,300
--    rows / ~28 MB.
--
--    Daily also removes a burst: the weekly sweep was deleting ~60k rows in one
--    transaction -- 6.1 s, 73,596 dirtied blocks, 139 MB of WAL at once.
--
--    This job is pure housekeeping with no user-facing latency, so changing its
--    schedule does not affect what the client experiences.
-- ---------------------------------------------------------------------------
select cron.alter_job(
  (select jobid from cron.job where jobname = 'cleanup-cron-history'),
  schedule := '10 3 * * *',
  command  := $$ DELETE FROM cron.job_run_details WHERE end_time < now() - interval '14 days'; $$
);

-- ---------------------------------------------------------------------------
-- 3. Verify. Expect tick-reminders and send-pending-emails still on
--    '* * * * *', cleanup-cron-history on '10 3 * * *', and the new
--    vacuum-pg-net-responses job on '20 * * * *'.
-- ---------------------------------------------------------------------------
select jobid, jobname, schedule, active from cron.job order by jobid;
