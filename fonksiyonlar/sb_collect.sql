CREATE OR REPLACE FUNCTION public.sb_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- Yalnız piyasa_degeri yenilenir (ABD: Sharadar daily, milyon $ → $; TR: EODHD fundamentals, TL). Ad/sektör/endüstri DOKUNULMAZ (Efe'nin elle düzeltmeleri var).
declare r record; v_us int := 0; v_tr int := 0; v_hata int := 0; v_n int; v_mc numeric; v_kalan int;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.sirket_bilgi_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    if r.pazar='US' then
      if r.st = 200 and r.c like 'ticker,date,marketcap%' then
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select s.code, d.mc from public.sirket_bilgi s
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=s.permaticker order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where s.pazar='US' and d.mc > 0)
        select count(*) into v_n from m;
        if v_n < 3000 then
          update public.sirket_bilgi_istek set durum='hata', hata='eşleşen '||v_n||' (<3000), yazılmadı' where pazar='US' and code='*'; v_hata := v_hata+1; continue;
        end if;
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select s.code, d.mc from public.sirket_bilgi s
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=s.permaticker order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where s.pazar='US' and d.mc > 0)
        update public.sirket_bilgi s set piyasa_degeri=m.mc, guncelleme=now() from m where s.pazar='US' and s.code=m.code;
        get diagnostics v_us = row_count;
        -- 16 Aralık 2026: IPO listesi (ATHunter) için aynı yanıttan ipo.piyasa_degeri
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select i.anahtar, d.mc from public.ipo i
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=i.anahtar order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where i.pazar='US' and d.mc > 0)
        update public.ipo i set piyasa_degeri=m.mc, pd_tarihi=current_date from m where i.pazar='US' and i.anahtar=m.anahtar;
        update public.sirket_bilgi_istek set durum='bitti', hata=null where pazar='US' and code='*';
        insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum) values(now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (ABD)',jsonb_build_object('guncellenen',v_us),'piyasa_degeri ← Sharadar daily','gece işi','tamam');
      else
        update public.sirket_bilgi_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where pazar='US' and code='*'; v_hata := v_hata+1;
      end if;
    else
      if r.st = 200 and r.c ~ '^[0-9]+(\.[0-9]+)?$' and r.c::numeric > 0 then
        update public.sirket_bilgi set piyasa_degeri=r.c::numeric, guncelleme=now() where pazar='TR' and code=r.code;
        update public.sirket_bilgi_istek set durum='bitti', hata=null where pazar='TR' and code=r.code; v_tr := v_tr+1;
      else
        update public.sirket_bilgi_istek set durum=case when r.deneme>=3 or r.st in (200,404) then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where pazar='TR' and code=r.code; v_hata := v_hata+1;
      end if;
    end if;
  end loop;
  select count(*) into v_kalan from public.sirket_bilgi_istek where pazar='TR' and durum in ('bekliyor','gonderildi');
  if v_tr > 0 and v_kalan = 0 then
    insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (BIST)',jsonb_build_object('bitti',count(*) filter(where durum='bitti'),'hata',count(*) filter(where durum='hata')),'piyasa_degeri ← EODHD fundamentals','gece işi','tamam' from public.sirket_bilgi_istek where pazar='TR';
  end if;
  return jsonb_build_object('us',v_us,'tr',v_tr,'sorun',v_hata,'tr_kalan',v_kalan);
end $function$;
