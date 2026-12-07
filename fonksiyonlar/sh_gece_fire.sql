CREATE OR REPLACE FUNCTION public.sh_gece_fire()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_key text; d0 date; n int := 0; r record;
begin
  select value into v_key from runner_settings where key='sharadar_key';
  select coalesce(max(j.at)::date - 2, current_date - 7) into d0 from sh_jobs j where j.k ~ '^gece_[a-z0-9]+$' and j.status='ok';
  d0 := least(d0, current_date - 2);
  for r in select * from (values
    ('gece_tickers', 'https://api.sharadar.com/v1.0/data/tickers?lastupdated.gte='||d0||'&limit=10000'),
    ('gece_actions', 'https://api.sharadar.com/v1.0/data/actions?date.gte='||d0||'&limit=10000'),
    ('gece_events',  'https://api.sharadar.com/v1.0/data/events?date.gte='||d0||'&limit=10000'),
    ('gece_fund',    'https://api.sharadar.com/v1.0/data/fundamentals?dimension=ARQ&lastupdated.gte='||d0||'&fields=ticker,dimension,calendardate,date,reportperiod,lastupdated,eps,epsdil,epsusd,netinccmn,revenue,sharesbas,shareswa,shareswadil,sharefactor,ncfcommon,marketcap,price&limit=10000'),
    ('gece_sp500',   'https://api.sharadar.com/v1.0/data/sp500?date.gte='||(d0 - 30)||'&limit=10000')
  ) v(jk, url) loop
    insert into sh_jobs(k, url, req, status, at)
    values (r.jk, r.url, net.http_get(r.url||'&api_key='||v_key, timeout_milliseconds:=300000), 'gonderildi', now())
    on conflict (k) do update set url=excluded.url, req=excluded.req, status='gonderildi', at=now();
    n := n + 1;
  end loop;
  update sh_jobs j set status='eski' where j.k ~ '^gece_[a-z0-9]+_s[0-9]+$' and j.status <> 'eski';
  return n;
end $function$;
