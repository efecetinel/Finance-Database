CREATE OR REPLACE FUNCTION public.ms_review_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create temp table _mr on commit drop as select year, symbol_id, exp(sum(ln(greatest(1+r,1e-6))))-1 yr, max(abs(r)) mx_m from ms_mret where r is not null group by 1,2;
 create temp table _sp on commit drop as select v.year, v.symbol_id, count(*) spk from rv_spk2 v group by 1,2;
 insert into ms_review
 with base as (
  select u.tier, u.symbol_id, u.year, u.rank_date, coalesce(u.cikis, (select min(n.rank_date) from universe_ms2 n where n.year=u.year+1), u.rank_date+365) end_d, u.mcap, u.adv,
   m.yr, m.mx_m, sp.spk,
   exists (select 1 from ms_mcap_set s where s.year=u.year and s.symbol_id=u.symbol_id and s.aktif) mfix,
   exists (select 1 from ms_splice_jumps j where j.symbol_id=u.symbol_id and j.date>u.rank_date and j.date<=u.rank_date+400) splice
  from universe_ms2 u left join _mr m on m.year=u.year and m.symbol_id=u.symbol_id left join _sp sp on sp.year=u.year and sp.symbol_id=u.symbol_id),
 s as (select *, case
   when splice then 'iflas sonrası seri eklentisi, çıkış yapıldı'
   when mx_m > 2 then 'bir ayda %'||round((mx_m*100)::numeric)||' hareket'
   when yr > 3 then 'yıllık getiri +%'||round((yr*100)::numeric)
   when yr < -0.9 then 'yıllık getiri %'||round((yr*100)::numeric)
   when mfix then 'piyasa değeri düzeltildi (SEC/EODHD)'
   when spk > 0 then 'fiyatsız hacim sıçraması ('||spk||' gün)' end sus from base),
 r as (select *, row_number() over (partition by tier, (sus is not null) order by md5(symbol_id::text||year||'r1')) rn,
   row_number() over (partition by tier order by mcap desc) rb from s)
 select tier, symbol_id, year, rank_date, end_d, mcap, adv, yr, case when rb<=2 and sus is null then 'katmanın en büyük piyasa değeri' else sus end
 from r where (sus is not null and rn<=6) or (sus is null and rn<=12) or rb<=2
 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values ('ms_review','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $function$;
