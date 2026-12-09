CREATE OR REPLACE FUNCTION public.ol_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; o record; v_ok int := 0; v_tek int := 0; v_h int := 0; v_son date;
begin
  select max(date) into v_son from public.sh_sep where date > current_date - 10;  -- son işlem günü
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.opsiyon_leaps_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    if r.st is distinct from 200 then
      update public.opsiyon_leaps_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where permaticker=r.permaticker; v_h := v_h+1; continue;
    end if;
    select * into o from public.ol_ozet(r.c);
    if o.durum='tamam' then
      insert into public.opsiyon_leaps(permaticker,ticker,tier,opsiyon_var,en_uzak_vade,vade_sayisi,leaps_vade_sayisi,leaps_acik_pozisyon,veri_tarihi,kaynak_mesaj,alindi,durum)
      values(r.permaticker,r.ticker,r.tier,case when o.opsiyon_var then true end,o.en_uzak_vade,nullif(o.vade_sayisi,0),case when o.opsiyon_var then o.leaps_vade_sayisi end,case when o.opsiyon_var then o.leaps_acik_pozisyon end,o.veri_tarihi,o.mesaj,now(),
        case when not o.opsiyon_var then 'kaynakta_veri_yok' when o.veri_tarihi < v_son then 'eski_veri' when o.leaps_vade_sayisi > 0 then 'leaps_var' else 'leaps_yok' end)
      on conflict (permaticker) do update set ticker=excluded.ticker,tier=excluded.tier,opsiyon_var=excluded.opsiyon_var,en_uzak_vade=excluded.en_uzak_vade,vade_sayisi=excluded.vade_sayisi,leaps_vade_sayisi=excluded.leaps_vade_sayisi,leaps_acik_pozisyon=excluded.leaps_acik_pozisyon,veri_tarihi=excluded.veri_tarihi,kaynak_mesaj=excluded.kaynak_mesaj,alindi=now(),durum=excluded.durum;
      update public.opsiyon_leaps_istek set durum='bitti', hata=null where permaticker=r.permaticker; v_ok := v_ok+1;
    else
      update public.opsiyon_leaps_istek set durum=case when r.deneme>=3 or o.durum='hata' then 'hata' else 'bekliyor' end, hata=o.mesaj where permaticker=r.permaticker; v_tek := v_tek+1;
    end if;
  end loop;
  return jsonb_build_object('bitti',v_ok,'tekrar_hata',v_tek,'http_hata',v_h,'kalan',(select count(*) from public.opsiyon_leaps_istek where durum in ('bekliyor','gonderildi')));
end $function$;
