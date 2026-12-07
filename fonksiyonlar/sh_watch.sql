CREATE OR REPLACE FUNCTION public.sh_watch()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  update sh_q set req=null, status='bekliyor' where status='gonderildi' and at < now() - interval '3 minutes';
  get diagnostics v_n = row_count;
  if exists (select 1 from sh_q where req is null or status in ('gonderildi','bekliyor')) and not exists (select 1 from cron.job where jobname='sh-sep') then
    perform cron.schedule('sh-sep', '1 seconds', 'set statement_timeout=0; select sh_tick()');
  end if;
  insert into runner_settings(key,value,updated_at) values ('sh_sep_durum',
    (select json_build_object('ok',count(*) filter (where status='ok'),'kalan',count(*) filter (where status is null or status in ('bekliyor','gonderildi')),'hata',count(*) filter (where status like 'hata%'),'takilan_sifirlanan',v_n,'saat',now())::text from sh_q), now())
    on conflict (key) do update set value=excluded.value, updated_at=now();
  return v_n;
end $function$;
