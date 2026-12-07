CREATE OR REPLACE FUNCTION public.av_cmp_send(a integer, b integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); i bigint;
begin
  for r in select * from av_cmp where n between a and b order by n loop
    insert into av_raw(fn,symbol,quarter,rid) values ('NEWS_SENTIMENT', r.code, 'cmp'||r.n,
      net.http_get('https://www.alphavantage.co/query?function=NEWS_SENTIMENT&tickers='||r.code||'&time_from='||to_char(r.date-3,'YYYYMMDD')||'T0000&time_to='||to_char(r.date+3,'YYYYMMDD')||'T2359&limit=1000&apikey='||k)) returning id into i;
    update av_cmp set av_id=i where n=r.n;
  end loop; return b-a+1; end $function$;
