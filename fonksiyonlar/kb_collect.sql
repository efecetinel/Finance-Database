CREATE OR REPLACE FUNCTION public.kb_collect(p_max integer DEFAULT 400)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; rj jsonb; v_cells text[]; v_type text; v_href text; v_fn text; v_doc text; v_met text;
        v_ne int; v_nd int; v_acc text; n_s int := 0; n_i int := 0; n_e int := 0; v_row text; v_best int; v_seq int;
begin
  -- submissions sayfaları
  for r in select s.cik, s.sayfa, h.status_code, h.content from kazanc_bulten_sub s
           join net._http_response h on h.id = s.req and h.created >= s.at - interval '2 minutes'
           where s.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb;
        rj := case when r.sayfa = 'ana' then j->'filings'->'recent' else j end;
        insert into kazanc_bulten_8k(cik, accession, form, kabul, maddeler)
        select r.cik, rj->'accessionNumber'->>(i::int-1), f,
               ((rj->'acceptanceDateTime'->>(i::int-1))::timestamptz at time zone 'America/New_York'), rj->'items'->>(i::int-1)
        from jsonb_array_elements_text(rj->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A')
        on conflict (accession) do nothing;
        if r.sayfa = 'ana' then
          insert into kazanc_bulten_sub(cik, sayfa, durum)
          select r.cik, f->>'name', 'bekliyor' from jsonb_array_elements(coalesce(j->'filings'->'files','[]'::jsonb)) f
          where exists (select 1 from kazanc_bulten_istek q where q.cik = r.cik and q.adim = 'acc_ara'
                        and coalesce(q.et::date, q.d0d) between (f->>'filingFrom')::date - 3 and (f->>'filingTo')::date + 3)
          on conflict do nothing;
        end if;
        update kazanc_bulten_sub set durum = 'bitti' where cik = r.cik and sayfa = r.sayfa;
      else
        update kazanc_bulten_sub set durum = 'hata', deneme = coalesce(deneme,0) + 1 where cik = r.cik and sayfa = r.sayfa;
        n_e := n_e + 1;
      end if;
      n_s := n_s + 1;
    exception when others then
      update kazanc_bulten_sub set durum = 'hata', deneme = coalesce(deneme,0) + 1 where cik = r.cik and sayfa = r.sayfa;
      n_e := n_e + 1;
    end;
  end loop;

  -- index ve belge yanıtları
  for r in select q.permaticker, q.d0d, q.cik, q.accession, q.adim, q.belge_adi, h.status_code, h.content
           from kazanc_bulten_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' limit p_max loop
    begin
      if r.status_code <> 200 or r.content is null then
        update kazanc_bulten_istek set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = 'http '||coalesce(r.status_code::text,'?')
        where permaticker = r.permaticker and d0d = r.d0d;
        n_e := n_e + 1;
      elsif r.adim = 'index' then
        v_doc := null; v_fn := null; v_best := 99; v_seq := 0;
        for v_row in select (regexp_matches(r.content, '<tr(.*?)</tr>', 'gi'))[1] loop
          v_cells := array(select regexp_replace((regexp_matches(v_row, '<td(.*?)</td>', 'gi'))[1], '^[^>]*>', ''));
          if array_length(v_cells,1) >= 4 then
            v_type := upper(trim(regexp_replace(v_cells[4], '<[^>]*>', '', 'g')));
            v_href := substring(v_cells[3] from 'href="([^"]+)"');
            v_seq := v_seq + 1;
            if v_href is not null and v_type ~ '^EX-99' and v_href !~* '\.(pdf|jpg|jpeg|gif|png|zip|xls|xlsx)$' then
              if v_type ~ '^EX-99\.0*1$' and v_best > 1 then
                v_best := 1; v_doc := v_href; 
              elsif v_best > 2 then
                v_best := 2; v_doc := v_href;
              end if;
            end if;
          end if;
        end loop;
        if v_doc is not null then
          v_doc := regexp_replace(v_doc, '^/ix\?doc=', '');
          if v_doc !~* '^https?://' then v_doc := 'https://www.sec.gov'||v_doc; end if;
          v_fn := regexp_replace(v_doc, '^.*/', '');
          update kazanc_bulten_istek set adim = 'belge', url = v_doc, belge_adi = v_fn, durum = 'bekliyor', req = null, deneme = 0, hata = null
          where permaticker = r.permaticker and d0d = r.d0d;
        else
          insert into kazanc_bulten(accession, cik, permaticker, d0d, belge_adi, metin, karakter, durum, indirildi)
          values (r.accession, r.cik, r.permaticker, r.d0d, null, null, null, 'ek_yok', now())
          on conflict (accession) do update set cik = excluded.cik, permaticker = excluded.permaticker, d0d = excluded.d0d,
            belge_adi = null, metin = null, karakter = null, durum = 'ek_yok', indirildi = now();
          update kazanc_bulten_istek set adim = 'bitti', durum = 'ek_yok' where permaticker = r.permaticker and d0d = r.d0d;
        end if;
        n_i := n_i + 1;
      elsif r.adim = 'belge' then
        v_met := public.kb_duz(r.content, r.belge_adi ~* '\.txt$');
        insert into kazanc_bulten(accession, cik, permaticker, d0d, belge_adi, metin, karakter, durum, indirildi)
        values (r.accession, r.cik, r.permaticker, r.d0d, r.belge_adi, v_met, char_length(v_met), 'tamam', now())
        on conflict (accession) do update set cik = excluded.cik, permaticker = excluded.permaticker, d0d = excluded.d0d,
          belge_adi = excluded.belge_adi, metin = excluded.metin, karakter = excluded.karakter, durum = 'tamam', indirildi = now();
        update kazanc_bulten_istek set adim = 'bitti', durum = 'tamam' where permaticker = r.permaticker and d0d = r.d0d;
        n_i := n_i + 1;
      end if;
    exception when others then
      update kazanc_bulten_istek set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = left(sqlerrm,200)
      where permaticker = r.permaticker and d0d = r.d0d;
      n_e := n_e + 1;
    end;
  end loop;

  -- zaman aşımı (yanıt 10 dk'da gelmediyse)
  update kazanc_bulten_sub s set durum = 'hata', deneme = coalesce(deneme,0) + 1
  where s.durum = 'gonderildi' and s.at < now() - interval '10 minutes'
    and not exists (select 1 from net._http_response h where h.id = s.req and h.created >= s.at - interval '2 minutes');
  update kazanc_bulten_istek q set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = 'zaman aşımı'
  where q.durum = 'gonderildi' and q.at < now() - interval '10 minutes'
    and not exists (select 1 from net._http_response h where h.id = q.req and h.created >= q.at - interval '2 minutes');

  -- yeniden deneme (en çok 3)
  update kazanc_bulten_sub set durum = 'bekliyor', req = null where durum = 'hata' and coalesce(deneme,0) < 3;
  update kazanc_bulten_istek set durum = 'bekliyor', req = null where durum = 'hata' and coalesce(deneme,0) < 3 and adim in ('index','belge');

  -- accession eşleştirme (CIK'in tüm sayfaları bitince)
  for r in select q.* from kazanc_bulten_istek q
           where q.adim = 'acc_ara'
             and exists (select 1 from kazanc_bulten_sub s where s.cik = q.cik)
             and not exists (select 1 from kazanc_bulten_sub s where s.cik = q.cik and s.durum in ('bekliyor','gonderildi','hata')) loop
    if r.et is null then
      -- aşama 4 (ATH listesi): d0d = 8-K günü; önce aynı gün, yoksa bir önceki gün, tek 2.02 dosyası
      select count(*) into v_ne from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d and k.maddeler like '%2.02%';
      select count(*) into v_nd from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d - 1 and k.maddeler like '%2.02%';
      v_acc := null;
      if v_ne = 1 then select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d and k.maddeler like '%2.02%';
      elsif v_ne = 0 and v_nd = 1 then select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d - 1 and k.maddeler like '%2.02%';
      end if;
    else
    select count(*) into v_ne from kazanc_bulten_8k k where k.cik = r.cik and k.kabul = r.et and k.maddeler like '%2.02%';
    select count(*) into v_nd from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.et::date and k.maddeler like '%2.02%';
    v_acc := null;
    if v_ne = 1 then
      select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul = r.et and k.maddeler like '%2.02%';
    elsif v_ne = 0 and v_nd = 1 then
      select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.et::date and k.maddeler like '%2.02%';
    end if;
    end if;
    if v_acc is not null then
      update kazanc_bulten_istek set accession = v_acc, adim = 'index', durum = 'bekliyor', req = null, deneme = 0,
        url = 'https://www.sec.gov/Archives/edgar/data/'||r.cik||'/'||replace(v_acc,'-','')||'/'||v_acc||'-index.htm',
        hata = case when v_ne = 1 then 'tam_saat' else 'ayni_gun' end
      where permaticker = r.permaticker and d0d = r.d0d;
    else
      insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
      values ('yok-'||r.cik||'-'||r.d0d, r.cik, r.permaticker, r.d0d, 'bulunamadi', now())
      on conflict (accession) do update set durum = 'bulunamadi', indirildi = now();
      update kazanc_bulten_istek set adim = 'bitti', durum = 'bulunamadi', hata = 'tam='||v_ne||' gun='||v_nd
      where permaticker = r.permaticker and d0d = r.d0d;
    end if;
  end loop;

  return jsonb_build_object('sayfa', n_s, 'istek', n_i, 'hata', n_e,
    'kalan', (select count(*) from kazanc_bulten_istek where adim <> 'bitti'),
    'bekleyen_sayfa', (select count(*) from kazanc_bulten_sub where durum in ('bekliyor','gonderildi')));
end $function$;
