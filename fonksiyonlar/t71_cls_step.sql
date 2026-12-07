CREATE OR REPLACE FUNCTION public.t71_cls_step()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
 if not exists (select 1 from t71_cls_queue) then perform cron.unschedule('t71cls'); return; end if;
 perform net.http_post(url:='https://tradelabb.lovable.app/api/public/classify-moves', body:='{"limit":200}'::jsonb,
  headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select trim(both '"' from value::text) from runner_settings where key='runner_token')), timeout_milliseconds:=300000);
end $function$;
