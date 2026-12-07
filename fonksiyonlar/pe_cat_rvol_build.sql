CREATE OR REPLACE FUNCTION public.pe_cat_rvol_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int; begin
insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, side, entry, ret_20, ret_60, bench_60, year, size_bucket, extra, ret_pct)
select 36, 'sh_sep', p.permaticker::bigint*100000 + (p.d0d - date '2000-01-01'), null, e.ticker, 'US', (p.d0d::timestamp + time '16:00') at time zone 'America/New_York', 'long', e.pp1,
 (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date>=e.dp1 and s.date<=coalesce(e.dlast,e.dp61) order by s.date offset 20 limit 1)/nullif(e.pp1,0)-1,
 e.pp61/nullif(e.pp1,0)-1, (e.pp61/nullif(e.pp1,0)-1) - p.drift, extract(year from p.d0d)::int, 'Micro',
 jsonb_build_object('_pk', p.permaticker, '_d', p.dec::text, '_p', p.per, 'RVOL dilimi', p.dec, 'RVOL', replace(to_char(p.v,'FM9990.0'),'.',',')||'x',
   'Açıklama tepkisi (micro ortalaması üstü)', pe_p(r.ear), '60 gün (micro ortalaması üstü)', pe_p(p.drift),
   '8-K saati (New York)', coalesce(to_char(e.et,'DD.MM.YYYY HH24:MI'),'yok (hacimle seçildi)')),
 e.pp61/nullif(e.pp1,0)-1
from pe_set p join pe_ev2 e on e.permaticker=p.permaticker and e.ea=p.ea
left join pe_r4 r on r.permaticker=p.permaticker and r.ea=p.ea
where p.sname='rv20' and p.tier='micro';
get diagnostics n=row_count;
insert into runner_settings(key,value) values ('pe_cat_rvol', n::text) on conflict (key) do update set value=excluded.value;
return n; end $function$;
