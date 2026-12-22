CREATE OR REPLACE FUNCTION public.bist_mali_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record;
begin
  for r in select b.symbol_id, h.status_code, h.content, h.error_msg, h.timed_out from bist_mali_ham b
           join net._http_response h on h.id=b.req_id and h.created >= b.fired_at - interval '2 minutes' where b.durum='gonderildi' loop
    begin
      if r.status_code=200 and r.content ~ '^\s*[\{\[]' then
        update bist_mali_ham set ham=r.content::jsonb, durum='bitti', alindi=now() where symbol_id=r.symbol_id;
      else
        update bist_mali_ham set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where symbol_id=r.symbol_id;
      end if;
    exception when others then update bist_mali_ham set durum='hata', hata=left(sqlerrm,150) where symbol_id=r.symbol_id;
    end;
  end loop;
  update bist_mali_ham set durum='tekrar' where durum='gonderildi' and fired_at < now()-interval '30 minutes';
  return (select jsonb_object_agg(durum, c) from (select durum, count(*) c from bist_mali_ham group by 1) z);
end $function$;
