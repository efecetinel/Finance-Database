CREATE OR REPLACE FUNCTION public.sn_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; v_n int; v_tp int; n_ok int := 0; n_err int := 0;
begin
  for r in select q.*, h.status_code, h.content, h.error_msg from stocknews_istek q
           join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(ltrim(r.content),1) = '{' then
        j := r.content::jsonb;
        v_tp := coalesce((j->>'total_pages')::int, 0);
        insert into stocknews_haber(eid, permaticker, sorgu_ticker, haber_tarihi, baslik, metin, kaynak, url, tip, sentiment, topics, tickers, cekildi)
        select r.eid, r.permaticker, r.adaylar[r.aday_i], (e->>'date')::timestamptz, e->>'title', e->>'text', e->>'source_name',
               e->>'news_url', e->>'type', e->>'sentiment', e->'topics', e->'tickers', now()
        from jsonb_array_elements(case when jsonb_typeof(j->'data')='array' then j->'data' else '[]'::jsonb end) e
        where e->>'news_url' is not null
        on conflict (eid, url) do nothing;
        get diagnostics v_n = row_count;
        if jsonb_array_length(coalesce(case when jsonb_typeof(j->'data')='array' then j->'data' end,'[]'::jsonb)) > 0 then
          if r.sayfa < v_tp then
            update stocknews_istek set sayfa = sayfa + 1, durum = 'bekliyor', haber = haber + v_n where eid = r.eid;
          else
            update stocknews_istek set durum = 'bitti', bulunan_ticker = adaylar[aday_i], haber = haber + v_n where eid = r.eid;
          end if;
        elsif r.aday_i < coalesce(array_length(r.adaylar,1),1) then
          update stocknews_istek set aday_i = aday_i + 1, sayfa = 1, durum = 'bekliyor' where eid = r.eid;
        else
          insert into stocknews_bos values (r.eid, to_jsonb(r.adaylar), left(r.content, 500))
            on conflict (eid) do update set denenen_tickerlar = excluded.denenen_tickerlar, cevap = excluded.cevap;
          update stocknews_istek set durum = 'bos' where eid = r.eid;
        end if;
        n_ok := n_ok + 1;
      else
        update stocknews_istek set durum = case when deneme >= 4 then 'hata' else 'bekliyor' end,
          hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||' '||coalesce(left(r.content,120),'') where eid = r.eid;
        n_err := n_err + 1;
      end if;
    exception when others then
      update stocknews_istek set durum = 'hata', hata = left(sqlerrm,200) where eid = r.eid;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('islenen', n_ok, 'hata', n_err,
    'kalan', (select count(*) from stocknews_istek where durum in ('bekliyor','gonderildi')));
end $function$;
