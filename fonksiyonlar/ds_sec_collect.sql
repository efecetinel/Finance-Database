CREATE OR REPLACE FUNCTION public.ds_sec_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; n int := 0; m int;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content from ds_sec_istek q join net._http_response h on h.id=q.req and h.created >= q.at - interval '2 minutes' where q.durum='gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb->'filings'->'recent';
        insert into ds_8k_ek (acc, cik, permaticker, form, dosya_gunu, kabul, maddeler)
        select j->'accessionNumber'->>(i::int-1), r.cik, r.permaticker, f, (j->'filingDate'->>(i::int-1))::date,
               (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'items'->>(i::int-1)
        from jsonb_array_elements_text(j->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A') and (j->'items'->>(i::int-1)) like '%2.02%' and (j->'filingDate'->>(i::int-1))::date >= '2024-06-01'
        on conflict (acc) do nothing;
        get diagnostics m = row_count; n := n + m;
        update ds_sec_istek set durum='bitti' where cik=r.cik;
      else
        update ds_sec_istek set durum = case when r.status_code in (429,500,502,503) then 'tekrar' else 'hata' end, hata=coalesce(r.status_code::text,'') where cik=r.cik;
      end if;
    exception when others then update ds_sec_istek set durum='hata', hata=left(sqlerrm,150) where cik=r.cik;
    end;
  end loop;
  return jsonb_build_object('yeni', n, 'durum', (select jsonb_object_agg(durum, c) from (select durum, count(*) c from ds_sec_istek group by 1) z));
end $function$;
