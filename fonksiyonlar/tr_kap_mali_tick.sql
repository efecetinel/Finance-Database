CREATE OR REPLACE FUNCTION public.tr_kap_mali_tick()
 RETURNS text
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
-- KAP sayfası 429 dönebiliyor: istekler arası en az 6 sn, 429 sonrası 15 dk (429 deneme sayılmaz) bekleme
declare r record; k int;
begin
  for r in select d.disclosure_index, d.deneme, h.status_code, h.content, h.error_msg from tr_kap_mali_durum d
           join net._http_response h on h.id=d.rid and h.created >= d.at - interval '2 minutes' where d.durum='gonderildi' loop
    if r.status_code=200 and position('financial-table tbl_' in r.content) > 0 then
      begin
        k := tr_kap_mali_parse(r.disclosure_index, r.content);
        update tr_kap_mali_durum set durum=case when k>0 then 'okundu' else 'bos' end, n_satir=k, hata=null where disclosure_index=r.disclosure_index;
      exception when others then
        update tr_kap_mali_durum set durum='hata', hata='parse: '||left(sqlerrm,120) where disclosure_index=r.disclosure_index;
      end;
    elsif r.status_code=200 then
      update tr_kap_mali_durum set durum='bos', n_satir=0, hata='tablo yok' where disclosure_index=r.disclosure_index;
    elsif r.status_code=429 then
      update tr_kap_mali_durum set durum='bekliyor', deneme=greatest(r.deneme-1,0), rid=null, hata='429' where disclosure_index=r.disclosure_index;
    else
      update tr_kap_mali_durum set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, rid=null,
        hata=coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'') where disclosure_index=r.disclosure_index;
    end if;
  end loop;
  update tr_kap_mali_durum set durum=case when deneme>=3 then 'hata' else 'bekliyor' end, rid=null, hata='yanit yok'
   where durum='gonderildi' and at < now() - interval '3 minutes';
  if exists (select 1 from tr_kap_mali_durum where hata='429' and at > now() - interval '15 minutes') then return 'bekleme (429)'; end if;
  if exists (select 1 from tr_kap_mali_durum where at > now() - interval '6 seconds') then return 'aralik'; end if;
  for r in select disclosure_index from tr_kap_mali_durum where durum='bekliyor' order by (kaynak='gece') desc, yil desc, donem desc, disclosure_index desc limit 1 loop
    update tr_kap_mali_durum set durum='gonderildi', at=now(), deneme=deneme+1,
      rid = net.http_get('https://www.kap.org.tr/tr/Bildirim/'||r.disclosure_index, headers := '{"User-Agent":"Mozilla/5.0","Accept":"text/html"}'::jsonb, timeout_milliseconds := 90000)
    where disclosure_index=r.disclosure_index;
    return 'gonderildi '||r.disclosure_index;
  end loop;
  if not exists (select 1 from tr_kap_mali_durum where durum in ('bekliyor','gonderildi')) then
    perform cron.alter_job((select jobid from cron.job where jobname='kap-mali-tick'), active := false);
    insert into veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'tr_kap_mali','KAP finansal rapor okuyucusu turu bitti',
      jsonb_build_object('okundu',count(*) filter (where durum='okundu'),'bos',count(*) filter (where durum='bos'),'hata',count(*) filter (where durum='hata'),
        'satir',(select count(*) from tr_kap_mali)), 'tr_kap_mali_tick','gece işi / ilk yükleme', 'tamam'
    from tr_kap_mali_durum where at > now() - interval '12 hours';
    return 'bitti';
  end if;
  return 'bekleniyor';
end $function$;
