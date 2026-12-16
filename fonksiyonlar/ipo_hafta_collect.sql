CREATE OR REPLACE FUNCTION public.ipo_hafta_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- 16 Aralık 2026 düzeltme: TR ilk gün = halkarz "Bist İlk İşlem Tarihi" ve sonrası ilk bar (öncesindeki listeleme öncesi barlar yok sayılır);
-- ilk_kapanis = İş Yatırım ham kapanışı (tr_isy), yoksa daily_bars close; ilk_acilis = daily_bars open × (ilk_kapanis / daily_bars close);
-- ad UTF-8 çift çözümü düzeltilir; "Kısmi Bölünme" (arz değil) alınmaz; fiyat aralıklı arzda arz_fiyati boş kalır (halkarz kesin fiyat vermiyor).
declare r record; v jsonb; v_nq int:=0; v_tr int:=0; v_bek int:=0; v_hata int:=0; v_onar int:=0; v_id bigint; v_ilk date;
begin
  for r in select i.*, h.status_code st, h.content c from public.ipo_istek i join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      if r.kaynak='nasdaq' then
        with x as (select e from jsonb_array_elements(case when jsonb_typeof(r.c::jsonb->'data'->'priced'->'rows')='array' then r.c::jsonb->'data'->'priced'->'rows' else '[]' end) e),
        u as (insert into public.ipo_nasdaq (deal_id, ticker, company, exchange, price, shares, amount, priced_date, status, ay, alindi)
              select e->>'dealID', e->>'proposedTickerSymbol', e->>'companyName', e->>'proposedExchange', nullif(replace(e->>'proposedSharePrice',',',''),'')::numeric,
                     nullif(replace(e->>'sharesOffered',',',''),'')::numeric, nullif(regexp_replace(e->>'dollarValueOfSharesOffered','[$,]','','g'),'')::numeric,
                     to_date(e->>'pricedDate','MM/DD/YYYY'), e->>'dealStatus', substr(r.ay,4), now() from x
              on conflict (deal_id) do update set price=excluded.price, shares=excluded.shares, amount=excluded.amount, priced_date=excluded.priced_date, status=excluded.status, alindi=now() returning 1)
        select count(*) into v_nq from u;
        update public.ipo_istek set durum='bitti' where ay=r.ay;
      elsif r.kaynak='halkarz_yil' then
        insert into public.ipo_istek (ay, kaynak, durum)
        select distinct 'hzd_'||s, 'halkarz_detay', 'bekliyor' from (select (regexp_matches(r.c, '<a href="https://halkarz.com/([a-z0-9-]+)/"', 'g'))[1] s) z
        where s ~ '-a-s(-[0-9]+)?$' and not exists (select 1 from public.ipo i where i.pazar='TR' and i.kaynak_id=z.s)
        on conflict (ay) do update set durum='bekliyor', req=null where public.ipo_istek.durum not in ('bitti','bolunme');
        update public.ipo_istek set durum='bitti' where ay=r.ay;
      elsif r.kaynak='halkarz_onar' then
        update public.ipo_istek set veri=public.ipo_hz_ayikla(r.c), durum='bitti' where ay=r.ay; v_onar := v_onar+1;
      else
        v := public.ipo_hz_ayikla(r.c);
        update public.ipo_istek set veri=v where ay=r.ay;
        if (v->>'bolunme')::boolean is true then update public.ipo_istek set durum='bolunme' where ay=r.ay; continue; end if;
        select id into v_id from public.symbols where exchange='IS' and code = coalesce((select new from public.tr_code_map where old=v->>'kod'), v->>'kod') limit 1;
        v_ilk := (v->>'ilk_islem')::date;
        if v_ilk is null or v_id is null or not exists (select 1 from public.daily_bars where symbol_id=v_id and date >= v_ilk) then
          update public.ipo_istek set durum='liste_bekliyor' where ay=r.ay; v_bek := v_bek+1; continue;
        end if;
        insert into public.ipo (pazar, anahtar, kod, arz_kodu, ad, borsa, sektor, endustri, arz_tarihi, ilk_islem, arz_fiyati, arz_adet, arz_tutari, para, arz_tutari_usd,
                                toplam_pay, halka_aciklik, ilk_acilis, ilk_kapanis, ilk_gun_getiri, kaynak, kaynak_id, guncelleme)
        select 'TR', v_id, s.code, v->>'kod', public.ipo_ad_duzelt(coalesce(sb.ad, s.name, s.code)), v->>'pazar', sb.sektor, sb.endustri, v_ilk, b.date,
               (v->>'fiyat')::numeric, (v->>'pay')::numeric, round((v->>'fiyat')::numeric*(v->>'pay')::numeric), 'TRY',
               round((v->>'fiyat')::numeric*(v->>'pay')::numeric / nullif(y.usdtry::numeric,0)), y.sermaye::numeric, round((v->>'pay')::numeric/nullif(y.sermaye::numeric,0),2),
               round((b.open*coalesce(y.close,b.close)/nullif(b.close,0))::numeric,4), coalesce(y.close,b.close)::numeric,
               round(coalesce(y.close,b.close)::numeric/nullif((v->>'fiyat')::numeric,0)-1,4), 'halkarz.com + EODHD (daily_bars) + İş Yatırım (sermaye, USDTRY)', substr(r.ay,5), now()
        from public.symbols s
        join lateral (select * from public.daily_bars d where d.symbol_id=s.id and d.date >= v_ilk order by d.date limit 1) b on true
        left join public.sirket_bilgi sb on sb.pazar='TR' and sb.code=s.code
        left join lateral (select close, usdtry, sermaye from public.tr_isy t where t.code=s.code and t.date = b.date) y on true
        where s.id=v_id
        on conflict (pazar, anahtar) do nothing;
        update public.ipo_istek set durum='bitti' where ay=r.ay; v_tr := v_tr+1;
      end if;
    exception when others then
      update public.ipo_istek set durum='hata' where ay=r.ay; v_hata := v_hata+1;
    end;
  end loop;
  return jsonb_build_object('nasdaq_satir',v_nq,'tr_yeni',v_tr,'tr_bekleyen',v_bek,'onar',v_onar,'hata',v_hata,
    'us_yeni', public.ipo_us_esle(), 'tr_bar', public.ipo_tr_bar_onar(), 'getiri', public.ipo_getiri_yenile(), 'pd_tr', public.ipo_pd_tr(),
    'detay_sirada', (select count(*) from public.ipo_istek where durum='bekliyor'));
end $function$;
