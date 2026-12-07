CREATE OR REPLACE FUNCTION public.acc_a_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare rd date;
begin
  select max(date) into rd from daily_bars where symbol_id=50666 and date<'2026-06-01';
  drop table if exists acc_a;
  create table acc_a as
  with spc as (select distinct c.cik from sp_cik c join sp500_periods p on p.symbol_id=c.symbol_id where c.cik is not null and rd between p.date_from and coalesce(p.date_to,'9999-12-31')),
  base as (select distinct on (n.cik) n.cik, n.ticker, n.name, n.exch from sec_now n join univ_cik u on u.cik=n.cik where n.exch in ('NYSE','Nasdaq') and u.tur='işletme' and n.cik not in (select cik from spc) order by n.cik, n.ticker),
  mp as (select m.cik, y.id from univ_map m join symbols y on y.code=m.code and y.exchange='US' where m.cik in (select cik from base)),
  fp as (select mp.cik, min(d.date) first_px from mp join daily_bars d on d.symbol_id=mp.id group by mp.cik),
  lastb as (select mp.cik, d.symbol_id, d.date, d.close, d.volume, row_number() over (partition by d.symbol_id order by d.date desc) rn
            from mp join daily_bars d on d.symbol_id=mp.id and d.date<=rd and d.date>rd-45),
  av as (select cik, max(adv) adv, max(c) close from (select cik, symbol_id, avg(close*volume) adv, max(close) filter (where date=rd) c from lastb where rn<=20 group by cik, symbol_id) z group by cik)
  select b.*, b.cik in (select cik from universe_ms2 where year=2026) in_univ, b.cik in (select cik from mp) mapped, fp.first_px, av.adv, av.close,
    case when b.cik in (select cik from universe_ms2 where year=2026) then 'evrende'
         when b.cik not in (select cik from mp) then 'eşleşme yok'
         when fp.first_px is null then 'fiyat yok'
         when fp.first_px > rd then 'sıralamadan sonra listelendi'
         when av.close is null then 'sıralama günü fiyat yok'
         when av.adv < 5e5 then 'hacim < 500 bin $'
         else 'diğer' end neden
  from base b left join fp on fp.cik=b.cik left join av on av.cik=b.cik;
end $function$;
