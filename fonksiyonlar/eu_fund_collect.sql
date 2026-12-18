CREATE OR REPLACE FUNCTION public.eu_fund_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; n_ok int := 0; n_err int := 0;
begin
  for r in select a.ticker, h.status_code, h.content, h.error_msg, h.timed_out from public.eu_aday a
           join net._http_response h on h.id = a.req_id and h.created >= a.fired_at - interval '2 minutes'
           where a.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and r.content ~ '^\s*\{' then
        update public.eu_aday set fund = r.content::jsonb, durum='bitti', alindi=now() where ticker=r.ticker; n_ok := n_ok+1;
      else
        update public.eu_aday set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where ticker=r.ticker; n_err := n_err+1;
      end if;
    exception when others then update public.eu_aday set durum='hata', hata=left(sqlerrm,150) where ticker=r.ticker; n_err := n_err+1;
    end;
  end loop;
  -- 30 dakikadır yanıtı gelmeyen istek yeniden sıraya alınır
  update public.eu_aday a set durum='tekrar' where a.durum='gonderildi' and a.fired_at < now() - interval '30 minutes'
    and not exists (select 1 from net._http_response h where h.id=a.req_id);
  return jsonb_build_object('ok', n_ok, 'hata', n_err,
    'kalan', (select count(*) from public.eu_aday where durum in ('bekliyor','tekrar','gonderildi')),
    'bitti', (select count(*) from public.eu_aday where durum='bitti'));
end $function$;
