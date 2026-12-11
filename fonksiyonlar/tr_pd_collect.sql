CREATE OR REPLACE FUNCTION public.tr_pd_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- BIST piyasa değeri: İş Yatırım HisseTekil (PD alanı, TL). sirket_bilgi.piyasa_degeri = son günün PD'si; günlük satırlar tr_isy'ye de eklenir.
declare r record; v_pd numeric; v_d date; v_ok int := 0; v_h int := 0; v_buyuk int := 0; v_eski numeric; v_kalan int;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.tr_pd_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 or left(r.c,1) <> '{' then raise exception 'HTTP % %', r.st, left(coalesce(r.c,''),60); end if;
      insert into public.tr_isy(code, date, close, high, low, aof, vol_tl, adj_close, sermaye, pd, usdtry)
      select r.code, to_date(x->>'HGDG_TARIH','DD-MM-YYYY'), (x->>'HG_KAPANIS')::float8, (x->>'HG_MAX')::float8, (x->>'HG_MIN')::float8, (x->>'HG_AOF')::float8,
             (x->>'HG_HACIM')::float8, (x->>'HGDG_KAPANIS')::float8, (x->>'SERMAYE')::float8, (x->>'PD')::float8, (x->>'DD_DEGER')::float8
      from jsonb_array_elements(coalesce(r.c::jsonb->'value','[]'::jsonb)) x on conflict do nothing;
      select (x->>'PD')::numeric, to_date(x->>'HGDG_TARIH','DD-MM-YYYY') into v_pd, v_d
      from jsonb_array_elements(coalesce(r.c::jsonb->'value','[]'::jsonb)) x where (x->>'PD')::numeric > 0
      order by to_date(x->>'HGDG_TARIH','DD-MM-YYYY') desc limit 1;
      if v_pd is null then
        update public.tr_pd_istek set durum='bos', hata='son 10 günde veri yok' where code=r.code; v_h := v_h+1; continue;
      end if;
      select piyasa_degeri into v_eski from public.sirket_bilgi where pazar='TR' and code=r.code;
      if v_eski > 0 and (v_pd/v_eski > 2 or v_pd/v_eski < 0.5) then v_buyuk := v_buyuk+1; end if;
      update public.sirket_bilgi set piyasa_degeri=v_pd, guncelleme=now() where pazar='TR' and code=r.code;
      update public.tr_pd_istek set durum='bitti', veri_tarihi=v_d, hata=null where code=r.code; v_ok := v_ok+1;
    exception when others then
      update public.tr_pd_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),150) where code=r.code; v_h := v_h+1;
    end;
  end loop;
  select count(*) into v_kalan from public.tr_pd_istek where durum in ('bekliyor','gonderildi');
  if v_ok > 0 and v_kalan = 0 then
    insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (BIST)',jsonb_build_object('bitti',count(*) filter(where durum='bitti'),'bos',count(*) filter(where durum='bos'),'hata',count(*) filter(where durum='hata'),'iki_kattan_fazla_degisen_son_tur',v_buyuk),'piyasa_degeri ← İş Yatırım HisseTekil PD','gece işi','tamam' from public.tr_pd_istek;
  end if;
  return jsonb_build_object('bitti',v_ok,'sorun',v_h,'buyuk_degisim',v_buyuk,'kalan',v_kalan);
end $function$;
