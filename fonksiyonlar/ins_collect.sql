CREATE OR REPLACE FUNCTION public.ins_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- Yalnız Form 4 linkindeki şirket CIK'i = sh_tickers2.cik olan işlemler alınır (ticker başka şirkete geçmişse yanlış şirket gelmesin)
declare r record; j jsonb; v_n int; v_len int; v_cik bigint; v_yab int; n_ok int := 0; n_err int := 0;
begin
  for r in select q.*, h.status_code, h.content, h.error_msg from insider_istek q
           join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(ltrim(r.content),1) = '[' then
        j := r.content::jsonb;
        select max(t.cik) into v_cik from sh_tickers2 t where t.permaticker = r.permaticker;
        with e as (select x, nullif(substring(x->>'link' from 'edgar/data/([0-9]+)/'),'')::bigint lcik from jsonb_array_elements(j) x)
        select count(*) filter (where v_cik is null or lcik = v_cik), count(*) filter (where v_cik is not null and lcik is distinct from v_cik)
          into v_len, v_yab from e;
        insert into insider_islem(eid, permaticker, sorgu_ticker, islem_tarihi, rapor_tarihi, sahip_adi, sahip_cik, iliski, unvan, kod,
                                  adet, fiyat, alis_satis, islem_sonrasi_adet, link, cekildi)
        select r.eid, r.permaticker, r.adaylar[r.aday_i], (x->>'transactionDate')::date, (x->>'reportDate')::date, x->>'ownerName', x->>'ownerCik',
               x->>'ownerRelationship', x->>'ownerTitle', x->>'transactionCode', (x->>'transactionAmount')::numeric, (x->>'transactionPrice')::numeric,
               x->>'transactionAcquiredDisposed', (x->>'postTransactionAmount')::numeric, x->>'link', now()
        from jsonb_array_elements(j) x
        where v_cik is null or nullif(substring(x->>'link' from 'edgar/data/([0-9]+)/'),'')::bigint = v_cik
        on conflict do nothing;
        get diagnostics v_n = row_count;
        update insider_istek set yabanci = yabanci + v_yab where eid = r.eid;
        if v_len > 0 then
          update insider_istek set durum = 'bitti', bulunan_ticker = adaylar[aday_i], islem = v_n, sinir_dolu = (jsonb_array_length(j) >= 1000) where eid = r.eid;
        elsif r.aday_i < coalesce(array_length(r.adaylar,1),1) then
          update insider_istek set aday_i = aday_i + 1, durum = 'bekliyor' where eid = r.eid;
        else
          insert into insider_bos values (r.eid, to_jsonb(r.adaylar), left(r.content, 500))
            on conflict (eid) do update set denenen_tickerlar = excluded.denenen_tickerlar, cevap = excluded.cevap;
          update insider_istek set durum = 'bos' where eid = r.eid;
        end if;
        n_ok := n_ok + 1;
      else
        update insider_istek set durum = case when deneme >= 6 then 'hata' else 'bekliyor' end,
          hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||' '||coalesce(left(r.content,120),'') where eid = r.eid;
        n_err := n_err + 1;
      end if;
    exception when others then
      update insider_istek set durum = 'hata', hata = left(sqlerrm,200) where eid = r.eid;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('islenen', n_ok, 'hata', n_err,
    'kalan', (select count(*) from insider_istek where durum in ('bekliyor','gonderildi')));
end $function$;
