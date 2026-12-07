CREATE OR REPLACE FUNCTION public.tr_fetch_collect2()
 RETURNS TABLE(o_kind text, o_status text, cnt bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; b jsonb; m int;
begin
  for r in select f.req_id, f.symbol_id, f.kind as k, h.status_code, h.content, h.error_msg, h.timed_out
           from tr_fetch f join net._http_response h on h.id = f.req_id where f.status='gönderildi' loop
    begin
      if r.status_code = 200 then
        b := r.content::jsonb;
        if r.k='eod' then
          if jsonb_typeof(b)='array' and jsonb_array_length(b) > 0 then m := ingest_daily_raw(r.symbol_id, b); else m := 0; end if;
        else
          insert into tr_raw as t (symbol_id, kind, body) values (r.symbol_id, r.k, b) on conflict (symbol_id, kind) do update set body=excluded.body;
          m := case when jsonb_typeof(b)='array' then jsonb_array_length(b) else 0 end;
        end if;
        update tr_fetch set status='bitti', n=m where req_id=r.req_id;
      else
        update tr_fetch set status='hata', err=coalesce(r.status_code::text,'')||' '||coalesce(r.error_msg,'')||case when r.timed_out then ' timeout' else '' end where req_id=r.req_id;
      end if;
    exception when others then
      update tr_fetch set status='hata', err=sqlerrm where req_id=r.req_id;
    end;
  end loop;
  return query select f.kind, f.status, count(*) from tr_fetch f group by 1,2 order by 1,2;
end $function$;
