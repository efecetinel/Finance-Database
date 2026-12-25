CREATE OR REPLACE FUNCTION public.tr_isy_mali_gece_baslat()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare son date := (date_trunc('quarter', (now() at time zone 'Europe/Istanbul')::date) - interval '1 day')::date; p jsonb; n int;
begin
  -- son 12 çeyrek sonu, en yeniden eskiye
  select jsonb_agg(jsonb_build_array(extract(year from d)::int, extract(month from d)::int) order by d desc) into p
  from (select (date_trunc('month', son) - (i*3 || ' months')::interval + interval '1 month' - interval '1 day')::date d from generate_series(0,11) i) z;
  insert into tr_isy_mali_gece_q(code, grp, parca, donemler, rid, at, durum, deneme, n_satir, hata, gun)
  select c.code, c.grp, k, jsonb_build_array(p->(k*4-4), p->(k*4-3), p->(k*4-2), p->(k*4-1)), null, null, 'bekliyor', 0, null, null, current_date
  from (
    -- son 3 yılda verisi olan şirketler, kendi grubuyla
    select distinct code, grp from tr_isy_mali where yil*100+donem >= (extract(year from son)::int-3)*100 + extract(month from son)::int
    union
    -- tr_evren'de olup tr_isy_mali'de hiç satırı olmayanlar (yeni halka arzlar): grubu bilinmediği için üç grup denenir
    select distinct e.code, g.grp from tr_evren e cross join (values ('XI_29'),('UFRS'),('UFRS_K')) g(grp)
    where e.code is not null and not exists (select 1 from tr_isy_mali m where m.code=e.code)
  ) c
  cross join generate_series(1,3) k
  on conflict (code, grp, parca) do update set donemler=excluded.donemler, rid=null, at=null, durum='bekliyor', deneme=0, n_satir=null, hata=null, gun=excluded.gun;
  update tr_isy_mali_gece_q set durum='pasif' where gun <> current_date and durum <> 'pasif';
  select count(*) into n from tr_isy_mali_gece_q where durum='bekliyor';
  perform cron.alter_job((select jobid from cron.job where jobname='isy-mali-tick'), active := true);
  return 'kuyruk '||n||', donemler '||p::text;
end $function$;
