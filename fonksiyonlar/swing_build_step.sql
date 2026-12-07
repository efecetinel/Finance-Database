CREATE OR REPLACE FUNCTION public.swing_build_step()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
declare q record; r jsonb;
begin
  if not pg_try_advisory_xact_lock(778899) then return jsonb_build_object('status','busy'); end if;
  select * into q from swing_build_queue b where b.status = 'bekliyor'
      and not (b.task in ('pecbo','refresh') and exists (select 1 from jobs j where j.kind = 'earnings' and j.status in ('bekliyor','çalışıyor')))
      order by b.id limit 1;
  if q is null then return jsonb_build_object('status','idle'); end if;
  update swing_build_queue set status = 'çalışıyor', started_at = now() where id = q.id;
  begin
    r := case q.task
      when 'splits' then swing_build_splits()
      when 'liq' then swing_build_liq(q.year)
      when 'ath' then swing_build_ath(q.year)
      when 'pecbo' then swing_build_pecbo(q.year)
      when 'refresh' then swing_refresh_events()
      else jsonb_build_object('error','bilinmeyen görev') end;
    update swing_build_queue set status = 'bitti', result = r, finished_at = now() where id = q.id;
  exception when others then
    update swing_build_queue set status = 'hata', error = sqlerrm, finished_at = now() where id = q.id;
  end;
  return jsonb_build_object('id', q.id, 'task', q.task, 'year', q.year, 'result', r);
end $function$;
