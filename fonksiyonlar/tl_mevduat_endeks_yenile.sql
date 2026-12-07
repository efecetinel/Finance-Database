CREATE OR REPLACE FUNCTION public.tl_mevduat_endeks_yenile()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
-- 3 aylık vade dönüşü (yılda 4 kez bileşik): g = (1 + faiz×(1−stopaj)×91/365)^(gün/91) − 1; faiz = t'den önceki son haftalık TP.TRY.MT02
declare v_son date; v_n int;
begin
  select max(date) into v_son from macro_series where series_code = 'TP.TRY.MT02';
  with gun as (
    select d::date t from generate_series(date '2002-01-04', date '2009-12-31', interval '1 day') d where extract(isodow from d) < 6
    union
    select b.date from daily_bars b join symbols s on s.id = b.symbol_id
     where s.exchange = 'IS' and s.type = 'hisse' and b.date >= '2010-01-01' group by b.date having count(*) >= 20),
  g as (select t from gun where t <= least(v_son + 7, current_date)),
  f as (select g.t,
          case when g.t = date '2002-01-04' then (select value from macro_series where series_code='TP.TRY.MT02' and date = g.t)
               else (select m.value from macro_series m where m.series_code='TP.TRY.MT02' and m.date < g.t order by m.date desc limit 1) end faiz,
          (select s.oran from mevduat_stopaj s where s.baslangic <= g.t and (s.bitis is null or s.bitis >= g.t)) stopaj,
          g.t - lag(g.t) over (order by g.t) gun_farki
        from g),
  r as (select t, faiz::numeric faiz, stopaj,
          case when gun_farki is null then 0
               else round(power(1 + faiz::numeric/100 * (1 - stopaj) * 91 / 365, gun_farki::numeric / 91) - 1, 12) end net from f),
  e as (select t, faiz, stopaj, net, round(100 * exp(sum(ln(1 + net)) over (order by t)), 8) endeks from r)
  insert into tl_mevduat_endeks(tarih, faiz, stopaj, net_gunluk_getiri, endeks)
  select t, faiz, stopaj, net, endeks from e
  on conflict (tarih) do update set faiz = excluded.faiz, stopaj = excluded.stopaj, net_gunluk_getiri = excluded.net_gunluk_getiri, endeks = excluded.endeks
   where (tl_mevduat_endeks.faiz, tl_mevduat_endeks.stopaj, tl_mevduat_endeks.net_gunluk_getiri, tl_mevduat_endeks.endeks)
         is distinct from (excluded.faiz, excluded.stopaj, excluded.net_gunluk_getiri, excluded.endeks);
  get diagnostics v_n = row_count;
  return jsonb_build_object('degisen', v_n, 'son_haftalik', v_son, 'son_gun', (select max(tarih) from tl_mevduat_endeks), 'son_endeks', (select endeks from tl_mevduat_endeks order by tarih desc limit 1));
end $function$;
