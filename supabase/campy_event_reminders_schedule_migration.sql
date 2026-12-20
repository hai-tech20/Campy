-- Enable the existing event reminder and expired-event cleanup jobs.
-- Run after event_management_migration.sql and events_tickets_wallet_migration.sql.

create extension if not exists pg_cron with schema pg_catalog;

do $$
declare
  existing_job record;
begin
  if to_regprocedure('public.notify_event_reminders()') is null
    or to_regprocedure('public.close_expired_events()') is null then
    raise exception
      'Run the event migrations before scheduling event jobs';
  end if;

  for existing_job in
    select jobid
    from cron.job
    where jobname in (
      'campy-event-reminders',
      'campy-close-expired-events'
    )
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;

  perform cron.schedule(
    'campy-close-expired-events',
    '*/15 * * * *',
    'select public.close_expired_events()'
  );

  perform cron.schedule(
    'campy-event-reminders',
    '* * * * *',
    'select public.notify_event_reminders()'
  );
end
$$;
