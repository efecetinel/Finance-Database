CREATE OR REPLACE FUNCTION public.tr_kap_mali_kuyruk(p_yil integer, p_donem integer, p_kaynak text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- p_kaynak='gece': yalnız son 11 günde yayımlanan 'Finansal Rapor' bildirimleri (KAP gece işinin 10 günlük penceresi)
-- p_kaynak='ilk' : verilen yil/donem'in bildirimleri
declare n int;
begin
  insert into tr_kap_mali_durum(disclosure_index, code, yil, donem, durum, deneme, kaynak)
  select f.disclosure_index, btrim(split_part(f.stock_codes, ',', 1)), f.yil, f.donem, 'bekliyor', 0, p_kaynak
  from tr_kap_finansal_rapor f
  where f.subject = 'Finansal Rapor'
    and case when p_kaynak = 'gece' then f.publish_ts >= (now() at time zone 'Europe/Istanbul') - interval '11 days'
             else f.yil = p_yil and f.donem = p_donem end
  on conflict (disclosure_index) do nothing;
  get diagnostics n = row_count;
  if exists (select 1 from tr_kap_mali_durum where durum = 'bekliyor') then
    perform cron.alter_job((select jobid from cron.job where jobname='kap-mali-tick'), active := true);
  end if;
  return n;
end $function$;
