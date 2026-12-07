CREATE OR REPLACE FUNCTION public.kazanc_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare n_ok int := 0; n_err int := 0; n_yeni int := 0; r record; j jsonb; m int;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content, h.error_msg
           from kazanc_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb->'filings'->'recent';
        insert into kazanc_8k(acc, cik, permaticker, form, dosya_gunu, kabul, maddeler)
        select j->'accessionNumber'->>(i::int-1), r.cik, r.permaticker, f, (j->'filingDate'->>(i::int-1))::date,
               (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'items'->>(i::int-1)
        from jsonb_array_elements_text(j->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A') and (j->'items'->>(i::int-1)) like '%2.02%'
          and (j->'filingDate'->>(i::int-1))::date >= current_date - 400
        on conflict (acc) do nothing;
        get diagnostics m = row_count; n_yeni := n_yeni + m;
        update kazanc_istek set durum = 'bitti' where cik = r.cik; n_ok := n_ok + 1;
      else
        update kazanc_istek set durum = 'hata', hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'') where cik = r.cik; n_err := n_err + 1;
      end if;
    exception when others then
      update kazanc_istek set durum = 'hata', hata = left(sqlerrm,200) where cik = r.cik; n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('ok', n_ok, 'hata', n_err, 'yeni_kayit', n_yeni, 'toplam', (select count(*) from kazanc_8k), 'son_kabul', (select max(kabul) from kazanc_8k));
end $function$;
