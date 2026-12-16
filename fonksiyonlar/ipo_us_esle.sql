CREATE OR REPLACE FUNCTION public.ipo_us_esle()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  with n as (select * from public.ipo_nasdaq q where q.status='Priced' and q.price > 0 and q.priced_date >= current_date - 120
             and not exists (select 1 from public.ipo i where i.pazar='US' and i.kaynak_id=q.deal_id)),
  c as (select distinct on (n.deal_id) n.*, t.permaticker, t.name, t.exchange tex, t.sector, t.industry
        from n join public.sh_tickers2 t on t.permaticker in (
              select t1.permaticker from public.sh_tickers2 t1 where t1.ticker = n.ticker
              union select t1.permaticker from public.sh_tickers2 t1 where t1.isdelisted and t1.ticker like n.ticker||'%' and t1.ticker ~ ('^'||n.ticker||'[0-9]+$')
              union select t2.permaticker from public.sh_actions a join public.sh_tickers2 t2 on t2.ticker=a.ticker where a.action='tickerchangefrom' and a.contraticker=n.ticker)
        where t.firstpricedate between n.priced_date-3 and n.priced_date+15 and t.permaticker in (select permaticker from public.sh_q)
          and not exists (select 1 from public.ipo i where i.pazar='US' and i.anahtar=t.permaticker)
        order by n.deal_id, abs(t.firstpricedate-n.priced_date)),
  f as (select c.*, s.date d1, s.closeunadj::numeric k1, (s.open*s.closeunadj/nullif(s.close,0))::numeric a1,
          (select sharesbas::numeric from public.sh_fund fd where fd.permaticker=c.permaticker and fd.date >= s.date and fd.sharesbas>0 order by fd.date limit 1) pay
        from c join lateral (select * from public.sh_sep s where s.permaticker=c.permaticker and s.date >= c.priced_date order by s.date limit 1) s on true),
  i as (insert into public.ipo (pazar, anahtar, kod, arz_kodu, ad, borsa, sektor, endustri, arz_tarihi, ilk_islem, arz_fiyati, arz_adet, arz_tutari, para, arz_tutari_usd,
                               toplam_pay, halka_aciklik, ilk_acilis, ilk_kapanis, ilk_gun_getiri, kaynak, kaynak_id, guncelleme)
        select 'US', permaticker, (select ticker from public.sh_tickers2 x where x.permaticker=f.permaticker order by (not isdelisted) desc limit 1), ticker, name, tex, sector, industry,
               priced_date, d1, price, shares, amount, 'USD', amount, pay, round(shares/nullif(pay,0),4), round(a1,4), k1, round(k1/nullif(price,0)-1,4),
               'Nasdaq IPO takvimi + Sharadar', deal_id, now() from f
        on conflict (pazar, anahtar) do nothing returning 1)
  select count(*) into v_n from i;
  -- toplam payı sonradan gelenler
  update public.ipo i set toplam_pay=x.pay, halka_aciklik=round(i.arz_adet/x.pay,4), guncelleme=now()
  from (select i2.anahtar, (select sharesbas::numeric from public.sh_fund fd where fd.permaticker=i2.anahtar and fd.date >= i2.ilk_islem and fd.sharesbas>0 order by fd.date limit 1) pay
        from public.ipo i2 where i2.pazar='US' and i2.toplam_pay is null) x
  where i.pazar='US' and i.anahtar=x.anahtar and x.pay is not null;
  return v_n;
end $function$;
