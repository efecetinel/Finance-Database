CREATE OR REPLACE FUNCTION public.tr_kap_fr_gece_collect(p_son boolean DEFAULT false)
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; k int; toplam int := 0; once bigint; sonra bigint;
begin
  select count(*) into once from tr_kap_finansal_rapor;
  for r in select q.mt, q.at, h.status_code, h.content, h.error_msg, h.id hid from tr_kap_fr_gece_q q
           left join net._http_response h on h.id=q.rid and h.created >= q.at - interval '2 minutes' where q.durum='gonderildi' loop
    if r.hid is null then continue; end if;
    if r.status_code=200 and left(r.content,1)='[' then
      j := r.content::jsonb;
      insert into tr_kap_finansal_rapor
      select distinct on ((e->>'disclosureIndex')::bigint) (e->>'disclosureIndex')::bigint, to_timestamp(e->>'publishDate','DD.MM.YYYY HH24:MI:SS')::timestamp, e->>'stockCodes', e->>'kapTitle', e->>'subject', e->>'summary',
        nullif(e->>'year','')::int, nullif(e->>'period','')::int, e->>'ruleType', e->>'disclosureClass', e->>'disclosureType', e->>'disclosureCategory',
        (e->>'isLate')::boolean, (e->>'isOldKap')::boolean, e->>'modifyStatus', e->>'fundCode', e->>'relatedStocks'
      from jsonb_array_elements(j) e where e->>'disclosureIndex' is not null
      on conflict (disclosure_index) do update set publish_ts=excluded.publish_ts, stock_codes=excluded.stock_codes, kap_title=excluded.kap_title, subject=excluded.subject,
        summary=excluded.summary, yil=excluded.yil, donem=excluded.donem, rule_type=excluded.rule_type, dclass=excluded.dclass, dtype=excluded.dtype, dcategory=excluded.dcategory,
        is_late=excluded.is_late, is_old_kap=excluded.is_old_kap, modify_status=excluded.modify_status, fund_code=excluded.fund_code, related_stocks=excluded.related_stocks;
      get diagnostics k = row_count; toplam := toplam + k;
      update tr_kap_fr_gece_q set durum='bitti', n=jsonb_array_length(j) where mt=r.mt;
    else
      update tr_kap_fr_gece_q set durum='hata', hata=coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80), left(r.content,80),'') where mt=r.mt;
    end if;
  end loop;
  select count(*) into sonra from tr_kap_finansal_rapor;
  if p_son or not exists (select 1 from tr_kap_fr_gece_q where durum='gonderildi') then
    insert into veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'tr_kap_finansal_rapor','Gece işi (KAP FR son 10 gün)',
      jsonb_build_object('upsert',toplam,'yeni',sonra-once,'toplam',sonra,'istekler',(select jsonb_agg(jsonb_build_object('mt',mt,'durum',durum,'n',n,'hata',hata)) from tr_kap_fr_gece_q)),
      'tr_kap_fr_gece_collect','gece işi', case when exists (select 1 from tr_kap_fr_gece_q where durum<>'bitti') then 'kismi' else 'tamam' end
    where not exists (select 1 from veri_log where kapsam='tr_kap_finansal_rapor' and sorun like 'Gece işi%' and at > now() - interval '3 hours');
  end if;
  return 'upsert '||toplam||', yeni '||(sonra-once);
end $function$;
