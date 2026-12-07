CREATE OR REPLACE FUNCTION public.pe_cat_rvol_build2()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare n int; begin
 delete from catalog_events where setup_id=36;
 insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, side, entry, ret_20, ret_60, bench_60, year, size_bucket, extra, ret_pct)
 select 36, 'sh_sep', r.permaticker::bigint*100000 + (r.d0d - date '2000-01-01'), null, e.ticker, 'US', (r.d0d::timestamp + time '16:00') at time zone 'America/New_York', 'long', e.pp1,
  (select s.closeadj from sh_sep s where s.permaticker=r.permaticker and s.date>=e.dp1 and s.date<=coalesce(e.dlast,e.dp61) order by s.date offset 20 limit 1)/nullif(e.pp1,0)-1,
  e.pp61/nullif(e.pp1,0)-1, (e.pp61/nullif(e.pp1,0)-1) - r.drift, extract(year from r.d0d)::int, 'Micro',
  jsonb_build_object('_pk', r.permaticker, '_y', case when r.ear>0 then 'poz' else 'neg' end, '_d', r.rdec::text, '_p', r.per, '_g', r.gap, '_t', r.ear, '_rv', r.rv20,
   'Tepki', pe_p(r.ear*100), 'Gap', pe_p(r.gap*100), 'RVOL', replace(to_char(r.rv20,'FM9990.0'),'.',',')||'x', 'RVOL dilimi', r.rdec,
   '60 gün (micro ortalaması üstü)', pe_p(r.drift*100), '8-K saati (New York)', coalesce(to_char(e.et,'DD.MM.YYYY HH24:MI'),'yok (hacimle seçildi)')),
  e.pp61/nullif(e.pp1,0)-1
 from (select distinct on (x.permaticker, x.d0d) x.* from (select r.*, ntile(10) over (partition by r.qtr, (r.ear>0) order by r.rv20) rdec from pe_r4 r where r.tier='micro' and r.rv20>=0 and r.ear is not null) x order by x.permaticker, x.d0d, x.ea) r
 join pe_ev2 e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier
 where e.pp1 > 0;
 get diagnostics n=row_count;
 perform catalog_refresh_cache();
 insert into runner_settings(key,value) values ('pe_cat_rvol2', n::text||' '||now()) on conflict (key) do update set value=excluded.value;
 return n; end $function$;
