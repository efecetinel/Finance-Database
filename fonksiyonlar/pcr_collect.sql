CREATE OR REPLACE FUNCTION public.pcr_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; v_ok int := 0; v_tek int := 0; v_bos int := 0;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.pcr_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      j := r.c::jsonb;
      if j->>'put_call_ratio_full_chain' ~ '^[0-9]+(\.[0-9]+)?$' and j->>'date' = r.tarih::text then
        insert into public.macro_series(series_code,date,value) values('PCR_SPY', r.tarih, (j->>'put_call_ratio_full_chain')::numeric) on conflict (series_code,date) do nothing;
        update public.pcr_istek set durum='bitti', hata=null where tarih=r.tarih; v_ok := v_ok+1;
      elsif j ? 'Information' or j ? 'Note' then
        update public.pcr_istek set durum=case when r.deneme>=5 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),150) where tarih=r.tarih; v_tek := v_tek+1;
      else
        update public.pcr_istek set durum='bos', hata=left(r.c,150) where tarih=r.tarih; v_bos := v_bos+1;
      end if;
    exception when others then
      update public.pcr_istek set durum=case when r.deneme>=5 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),150) where tarih=r.tarih; v_tek := v_tek+1;
    end;
  end loop;
  return jsonb_build_object('bitti',v_ok,'tekrar',v_tek,'bos',v_bos,'kalan',(select count(*) from public.pcr_istek where durum in ('bekliyor','gonderildi')));
end $function$;
