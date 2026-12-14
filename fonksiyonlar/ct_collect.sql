CREATE OR REPLACE FUNCTION public.ct_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; v_tr jsonb; v_bas text; v_ad text[]; v_adok boolean; v_kb text; v_tk text; v_bk text; v_sonuc text;
  v_t text; v_q text; v_ileri text; v_bulundu int:=0; v_bos int:=0; v_emin int:=0; v_tekrar int:=0; v_ad_yok boolean;
begin
  for r in select i.*, h.status_code st, h.content c from public.call_transcript_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at where i.durum='gonderildi' loop
    v_t := r.adaylar[r.aday_i]; v_q := r.ceyrek_adaylari[r.ceyrek_i]; v_ileri := 'ceyrek'; v_sonuc := null; v_tk := null; v_bk := null; v_kb := null;
    begin
      if r.st is distinct from 200 or r.c not like '{%' then raise exception 'HTTP % %', r.st, left(r.c,100); end if;
      j := r.c::jsonb;
      if j ? 'Information' or j ? 'Note' then
        update public.call_transcript_istek set durum=case when r.deneme>=6 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),200) where eid=r.eid;
        v_tekrar := v_tekrar+1; continue;
      end if;
      v_tr := j->'transcript';
      if j ? 'Error Message' then v_sonuc := 'gecersiz_kod'; v_ileri := 'ticker';
      elsif jsonb_typeof(v_tr) is distinct from 'array' or jsonb_array_length(v_tr)=0 then v_sonuc := 'gorusme_yok';
      else
        select string_agg(coalesce(e->>'speaker','')||' '||coalesce(e->>'content',''), ' ' order by o) into v_bas from jsonb_array_elements(v_tr) with ordinality x(e,o) where o<=8;
        v_ad := public.ct_adlar(r.permaticker);
        v_adok := exists (select 1 from unnest(v_ad) w where lower(v_bas) ~ ('\m'||regexp_replace(w,'([.+*?^$()\[\]{}|\\-])','\\\1','g')||'\M'));
        if not v_adok then v_sonuc := 'sirket_adi_yok'; v_ileri := 'ticker';
        else
          select metin into v_kb from public.kazanc_bulten where permaticker=r.permaticker and durum='tamam' and d0d between r.d0d-1 and r.d0d+3 order by abs(d0d-r.d0d) limit 1;
          v_tk := public.ct_donem(v_bas); v_bk := public.ct_donem(v_kb);
          if v_kb is null then v_sonuc := 'bulten_yok';
          elsif split_part(v_tk,'|',1)<>'' and split_part(v_bk,'|',1)<>'' then
            v_sonuc := case when split_part(v_tk,'|',1)=split_part(v_bk,'|',1) then 'eslesti' else 'donem_farkli' end;
          elsif split_part(v_tk,'|',2)<>'' and split_part(v_bk,'|',2)<>'' then
            v_sonuc := case when split_part(v_tk,'|',2)=split_part(v_bk,'|',2) then 'eslesti' else 'donem_farkli' end;
          else v_sonuc := 'donem_belirsiz'; end if;
        end if;
      end if;
      update public.call_transcript_istek set denenen = denenen || jsonb_build_array(jsonb_build_object('t',v_t,'q',v_q,'sonuc',v_sonuc,'gorusme',v_tk,'bulten',v_bk)), hata=null where eid=r.eid;
      if v_sonuc='eslesti' then
        insert into public.call_transcript (eid, permaticker, sorgu_ticker, d0d, av_ceyrek, paragraf_no, konusmaci, unvan, metin, sentiment)
        select r.eid, r.permaticker, v_t, r.d0d, v_q, o::int, e->>'speaker', e->>'title', e->>'content',
               case when e->>'sentiment' ~ '^-?[0-9.]+$' then (e->>'sentiment')::numeric end
        from jsonb_array_elements(v_tr) with ordinality x(e,o)
        on conflict (eid, av_ceyrek, paragraf_no) do update set metin=excluded.metin, konusmaci=excluded.konusmaci, unvan=excluded.unvan, sentiment=excluded.sentiment, cekildi=now();
        update public.call_transcript_istek set durum='bulundu', bulunan_ticker=v_t, bulunan_ceyrek=v_q where eid=r.eid;
        v_bulundu := v_bulundu+1; continue;
      end if;
      -- sonraki aday
      if v_ileri='ceyrek' and r.ceyrek_i < array_length(r.ceyrek_adaylari,1) then
        update public.call_transcript_istek set ceyrek_i=ceyrek_i+1, durum='bekliyor', deneme=0 where eid=r.eid;
      elsif r.aday_i < array_length(r.adaylar,1) then
        update public.call_transcript_istek set aday_i=aday_i+1, ceyrek_i=1, durum='bekliyor', deneme=0 where eid=r.eid;
      else
        select exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc' in ('donem_belirsiz','bulten_yok')) into v_ad_yok from public.call_transcript_istek where eid=r.eid;
        update public.call_transcript_istek set durum=case when v_ad_yok then 'emin_degil' else 'bos' end where eid=r.eid;
        insert into public.call_transcript_bos (eid, denenen, cevap)
        select eid, denenen, case when v_ad_yok then 'Şirket adı tutan görüşme(ler) var ama dönem bültenle doğrulanamadı (donem_belirsiz/bulten_yok) — alınmadı'
                                  when exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc'='donem_farkli') then 'Şirket görüşmesi var ama hiçbir aday çeyrek bülten dönemiyle eşleşmedi'
                                  when exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc'='sirket_adi_yok') then 'Gelen metin(ler) başka şirkete ait (şirket adı yok); doğru görüşme bulunamadı'
                                  else 'Hiçbir ticker/çeyrek adayında görüşme yok' end
        from public.call_transcript_istek where eid=r.eid
        on conflict (eid) do update set denenen=excluded.denenen, cevap=excluded.cevap, guncellendi=now();
        if v_ad_yok then v_emin := v_emin+1; else v_bos := v_bos+1; end if;
      end if;
    exception when others then
      update public.call_transcript_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(sqlerrm,200) where eid=r.eid;
      v_tekrar := v_tekrar+1;
    end;
  end loop;
  return jsonb_build_object('bulundu',v_bulundu,'bos',v_bos,'emin_degil',v_emin,'tekrar',v_tekrar,
    'sirada',(select count(*) from public.call_transcript_istek where durum in ('bekliyor','gonderildi')));
end $function$;
