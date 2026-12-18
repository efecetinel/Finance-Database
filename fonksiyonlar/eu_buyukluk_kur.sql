CREATE OR REPLACE FUNCTION public.eu_buyukluk_kur()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare y int; n int := 0; m int;
begin
  perform set_config('statement_timeout','0',true);
  for y in 2000 .. extract(year from current_date)::int loop
    insert into public.eu_buyukluk(yil, symbol_id, tarih, kapanis, para, kapanis_usd, pay, pay_tarihi, piyasa_degeri_usd, nom_hacim20_usd, evren)
    select y, s.id, b.date, b.close, s.currency, b.close * fx.k, case when pc.c between 0.001 and 1000 then sh.pay * pc.c end, sh.d,
           case when pc.c between 0.001 and 1000 and b.close * fx.k * sh.pay * pc.c < 1e12
                and not (b.close * fx.k * sh.pay * pc.c > 1e9 and coalesce(h.nom,0) * fx.k < 1e-5 * b.close * fx.k * sh.pay * pc.c) then b.close * fx.k * sh.pay * pc.c end, h.nom * fx.k,
           coalesce((s.extra->>'evren')::boolean, true)
    from public.symbols s
    join lateral (select date, close, coalesce(split_factor,1) sf from public.daily_bars where symbol_id = s.id and date <= make_date(y,5,31) and date >= make_date(y,5,21) order by date desc limit 1) b on true
    join lateral (select case s.currency
                   when 'EUR' then (select close from public.daily_bars where symbol_id=71285 and date <= b.date order by date desc limit 1)
                   when 'GBX' then (select close from public.daily_bars where symbol_id=106155 and date <= b.date order by date desc limit 1) / 100
                   when 'GBP' then (select close from public.daily_bars where symbol_id=106155 and date <= b.date order by date desc limit 1)
                   when 'CHF' then 1 / (select close from public.daily_bars where symbol_id=106156 and date <= b.date order by date desc limit 1)
                   when 'SEK' then 1 / (select close from public.daily_bars where symbol_id=106157 and date <= b.date order by date desc limit 1)
                   when 'USD' then 1 end k) fx on true
    left join lateral (select avg(x.close * x.volume * coalesce(x.vol_factor,1) * coalesce(x.split_factor,1)) nom
                       from (select close, volume, vol_factor, split_factor from public.daily_bars where symbol_id = s.id and date <= b.date order by date desc limit 20) x) h on true
    left join lateral (select (v->>'dateFormatted')::date d, (v->>'shares')::float8 pay
                       from public.eu_aday a cross join lateral jsonb_each(coalesce(a.fund->'outstandingShares'->'quarterly', '{}'::jsonb)) j(k, v)
                       where a.ticker = s.extra->>'eodhd' and v->>'dateFormatted' ~ '^\d{4}-\d{2}-\d{2}$' and (v->>'shares')::float8 > 0
                         and (v->>'dateFormatted')::date <= b.date and (v->>'dateFormatted')::date >= b.date - 550
                       order by 1 desc limit 1) sh on true
    left join lateral (select public.eu_pay_carpan(s.id, b.date) c) pc on true
    where s.market in ('UK hisse','Avrupa hisse')
    on conflict (yil, symbol_id) do update set tarih=excluded.tarih, kapanis=excluded.kapanis, para=excluded.para, kapanis_usd=excluded.kapanis_usd,
      pay=excluded.pay, pay_tarihi=excluded.pay_tarihi, piyasa_degeri_usd=excluded.piyasa_degeri_usd, nom_hacim20_usd=excluded.nom_hacim20_usd, evren=excluded.evren;
    get diagnostics m = row_count; n := n + m;
  end loop;
  return n;
end $function$;
