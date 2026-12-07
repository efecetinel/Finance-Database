CREATE OR REPLACE FUNCTION public.tr_ff_tick()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare x date;
begin
  select d into x from tr_ff_q where sent is null order by d limit 1;
  if x is null then perform cron.unschedule('tr_ff_tick'); return; end if;
  update tr_ff_q set sent=now() where d=x;
  perform net.http_post(url:='https://vbarrmxzeqsldzboxvwb.supabase.co/functions/v1/vap_ff', body:=jsonb_build_object('date',x), headers:=jsonb_build_object('x-k','68483b29f5cd57fe5e7b3e34413e2f5272997bdf','Content-Type','application/json'), timeout_milliseconds:=120000);
end $function$;
