CREATE OR REPLACE FUNCTION public.ds_bilanco_kur()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into ds_bilanco (permaticker, e, kaynak)
  with gun as materialized (select distinct date d from sh_sep where permaticker = (select permaticker from sh_tickers2 where ticker='AAPL' and not isdelisted limit 1) and date >= '2024-06-01'),
  f as (
    select k.permaticker, (k.kabul at time zone 'America/New_York') t from kazanc_8k k where k.maddeler like '%2.02%' and k.permaticker is not null
    union
    select k.permaticker, (k.kabul at time zone 'America/New_York') t from ds_8k_ek k where k.maddeler like '%2.02%' and k.permaticker is not null
    union
    select t.permaticker, b.kabul from kazanc_bulten_8k b join sh_tickers2 t on t.cik=b.cik where b.maddeler like '%2.02%' and b.kabul >= '2024-06-01' and t.permaticker is not null),
  g as (select f.permaticker, (select min(gun.d) from gun where gun.d >= f.t::date + case when f.t::time >= '16:00' then 1 else 0 end) e from f where f.t >= '2024-06-01')
  select permaticker, e, '8k' from g where e is not null
  on conflict do nothing;
  get diagnostics n = row_count; return n;
end $function$;
