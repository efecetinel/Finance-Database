CREATE OR REPLACE FUNCTION public.haber_er_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; v_n int; v_tok int; v_kalan text; v_ok int:=0; v_tekrar int:=0; v_hata int:=0; v_haber int:=0;
begin
  for r in select s.*, h.status_code st, h.content c, h.headers hd, h.error_msg em from public.haber_er_sorgu s
           join net._http_response h on h.id=s.req and h.created >= s.at - interval '2 minutes' where s.durum='gonderildi' loop
    begin
      v_kalan := public.haber_er_baslik(r.hd,'X-RateLimit-Remaining');
      if v_kalan is not null then
        insert into public.runner_settings(key,value,updated_at) values ('newsapi_kalan', v_kalan, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
      end if;
      if r.st = 429 then
        update public.haber_er_sorgu set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata='429' where id=r.id; v_tekrar:=v_tekrar+1; continue;
      end if;
      if r.st is distinct from 200 then raise exception 'HTTP % %', r.st, left(coalesce(r.c, r.em),150); end if;
      j := r.c::jsonb;
      if jsonb_typeof(j->'articles'->'results') is distinct from 'array' then raise exception 'yanıt: %', left(r.c,150); end if;
      v_tok := nullif(public.haber_er_baslik(r.hd,'req-tokens'),'')::numeric::int;
      with a as (select e from jsonb_array_elements(j->'articles'->'results') e),
      ins as (insert into public.haber_er (uri, permaticker, code, yayin_utc, kaynak, baslik, url, tur, dil, olay_kimlik, tekrar, alaka, duygu, sorgu_id)
        select e->>'uri', r.permaticker, r.code, (e->>'dateTime')::timestamptz, e->'source'->>'title', e->>'title', e->>'url', e->>'dataType', e->>'lang',
               e->>'eventUri', (e->>'isDuplicate')::boolean, (e->>'relevance')::numeric::int,
               case when jsonb_typeof(e->'sentiment')='number' then (e->>'sentiment')::numeric end, r.id
        from a on conflict (uri, permaticker) do nothing returning 1)
      select count(*) into v_n from ins;
      update public.haber_er_sorgu set durum='tamam', toplam=(j->'articles'->>'totalResults')::int, gelen=jsonb_array_length(j->'articles'->'results'),
             token=v_tok, cekim_zamani=now(), hata=null where id=r.id;
      v_ok := v_ok+1; v_haber := v_haber + v_n;
    exception when others then
      update public.haber_er_sorgu set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(sqlerrm,200) where id=r.id;
      v_hata := v_hata+1;
    end;
  end loop;
  return jsonb_build_object('tamam',v_ok,'yeni_haber',v_haber,'tekrar',v_tekrar,'hata',v_hata,
    'kalan_token',(select value from public.runner_settings where key='newsapi_kalan'),
    'sirada',(select count(*) from public.haber_er_sorgu where durum in ('bekliyor','gonderildi')));
end $function$;
