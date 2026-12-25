CREATE OR REPLACE FUNCTION public.tr_isy_mali_gece_tick()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare r record; e jsonb; k int; v jsonb; y int; d int; nk int; once bigint;
begin
  -- 1) gelen yanıtları işle
  for r in select q.code, q.grp, q.parca, q.donemler, q.deneme, h.status_code, h.content, h.error_msg from tr_isy_mali_gece_q q
           join net._http_response h on h.id=q.rid and h.created >= q.at - interval '2 minutes' where q.durum='gonderildi' loop
    if r.status_code=200 and left(r.content,1)='{' and (r.content::jsonb->>'ok')='true' then
      e := coalesce(r.content::jsonb->'value','[]'::jsonb);
      nk := 0;
      for k in 1..4 loop
        y := (r.donemler->(k-1)->>0)::int; d := (r.donemler->(k-1)->>1)::int;
        select jsonb_object_agg(x->>'itemCode', (x->>('value'||k))::numeric) filter (where x->>('value'||k) ~ '^-?[0-9.]+$') into v from jsonb_array_elements(e) x;
        if v is not null and v <> '{}'::jsonb then
          insert into tr_isy_mali(code, grp, yil, donem, v, ilk_gorulme) values (r.code, r.grp, y, d, v, now())
          on conflict (code, yil, donem, grp) do update set v=excluded.v;
          nk := nk+1;
        end if;
      end loop;
      insert into tr_isy_mali_kalem(grp, item_code, ad)
      select distinct on (x->>'itemCode') r.grp, x->>'itemCode', btrim(x->>'itemDescTr') from jsonb_array_elements(e) x where x->>'itemCode' is not null
      on conflict (grp, item_code) do nothing;
      update tr_isy_mali_gece_q set durum='bitti', n_satir=nk where code=r.code and grp=r.grp and parca=r.parca;
    else
      update tr_isy_mali_gece_q set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, rid=null,
        hata=coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80), left(r.content,80),'')
      where code=r.code and grp=r.grp and parca=r.parca;
    end if;
  end loop;
  -- yanıtsız kalanlar
  update tr_isy_mali_gece_q set durum=case when deneme>=3 then 'hata' else 'bekliyor' end, rid=null, hata='yanit yok'
   where durum='gonderildi' and at < now() - interval '3 minutes';
  -- 2) tek istek (saniyede en fazla 1)
  for r in select code, grp, parca, donemler from tr_isy_mali_gece_q where durum='bekliyor' order by code, grp, parca limit 1 loop
    update tr_isy_mali_gece_q set durum='gonderildi', at=now(), deneme=deneme+1,
      rid = net.http_get('https://www.isyatirim.com.tr/_layouts/15/IsYatirim.Website/Common/Data.aspx/MaliTablo?companyCode='||r.code||'&exchange=TRY&financialGroup='||r.grp
        ||'&year1='||(r.donemler->0->>0)||'&period1='||(r.donemler->0->>1)||'&year2='||(r.donemler->1->>0)||'&period2='||(r.donemler->1->>1)
        ||'&year3='||(r.donemler->2->>0)||'&period3='||(r.donemler->2->>1)||'&year4='||(r.donemler->3->>0)||'&period4='||(r.donemler->3->>1), timeout_milliseconds:=60000)
    where code=r.code and grp=r.grp and parca=r.parca;
    return 'gonderildi '||r.code||'/'||r.parca;
  end loop;
  -- 3) bitti mi
  if not exists (select 1 from tr_isy_mali_gece_q where durum in ('bekliyor','gonderildi')) then
    perform cron.alter_job((select jobid from cron.job where jobname='isy-mali-tick'), active := false);
    insert into veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'tr_isy_mali','Gece işi (İş Yatırım MaliTablo son 12 dönem)',
      jsonb_build_object('istek_bitti',count(*) filter (where durum='bitti'),'istek_hata',count(*) filter (where durum='hata'),
        'yazilan_satir',sum(n_satir),'yeni_satir',(select count(*) from tr_isy_mali where ilk_gorulme > now() - interval '6 hours'),
        'toplam_satir',(select count(*) from tr_isy_mali),'kalem',(select count(*) from tr_isy_mali_kalem),
        'hata_ornek',(select jsonb_agg(code||'/'||parca||': '||hata) from (select * from tr_isy_mali_gece_q where durum='hata' limit 5) z)),
      'tr_isy_mali_gece_tick','gece işi', case when count(*) filter (where durum='hata')>0 then 'kismi' else 'tamam' end
    from tr_isy_mali_gece_q where gun=current_date or durum<>'pasif';
    return 'bitti';
  end if;
  return 'bekleniyor';
end $function$;
