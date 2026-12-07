CREATE OR REPLACE FUNCTION public.pe_sn_retry(n integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k int;
begin
  insert into pe_sn_ok2 select c.permaticker, c.t0, h.content::jsonb from pe_sn_chk2 c join net._http_response h on h.id=c.rid and h.created >= c.at - interval '2 minutes'
   where left(h.content,1)='{' and not exists (select 1 from pe_sn_ok2 o where o.permaticker=c.permaticker and o.t0=c.t0);
  update pe_sn_chk2 c set at=now(), rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||c.ticker||'&items=50&date='||to_char(c.new_d0-1,'MMDDYYYY')||'-'||to_char(c.d8k,'MMDDYYYY')||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=30000)
   where (c.permaticker, c.t0) in (select permaticker, t0 from pe_sn_chk2 x where not exists (select 1 from pe_sn_ok2 o where o.permaticker=x.permaticker and o.t0=x.t0) limit n);
  get diagnostics k = row_count; return k;
end $function$;
