CREATE OR REPLACE FUNCTION public.bist_fund_adim()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- Kart tradelab#57: BIST EODHD fundamentals (Earnings::History, outstandingShares). Geçici iş.
declare k text; r record; n_ok int:=0;
begin
  for r in select b.symbol_id, h.status_code, h.content, h.error_msg, h.timed_out from bist_fund b
           join net._http_response h on h.id=b.req_id and h.created >= b.fired_at - interval '2 minutes' where b.durum='gonderildi' loop
    if r.status_code=200 and r.content ~ '^\s*\{' then
      update bist_fund set fund=r.content::jsonb, durum='bitti', alindi=now() where symbol_id=r.symbol_id; n_ok:=n_ok+1;
    else
      update bist_fund set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
        hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where symbol_id=r.symbol_id;
    end if;
  end loop;
  update bist_fund set durum='tekrar' where durum='gonderildi' and fired_at < now()-interval '30 minutes';
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, ticker from bist_fund where durum in ('bekliyor','tekrar') order by symbol_id limit 150 loop
    update bist_fund set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=General::Code,General::ISIN,General::IsDelisted,Earnings::History,outstandingShares,SharesStats&fmt=json&api_token='||k, timeout_milliseconds=>60000),
      fired_at=now(), durum='gonderildi' where symbol_id=r.symbol_id;
  end loop;
  if not exists (select 1 from bist_fund where durum in ('bekliyor','tekrar','gonderildi')) then perform cron.unschedule('bist-fund'); end if;
  return jsonb_build_object('ok',n_ok);
end $function$;
