CREATE OR REPLACE FUNCTION public.vix_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare v_c text; v_s int; n_yeni int := 0; n_deg int := 0;
begin
  select h.content, h.status_code into v_c, v_s from vix_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes' where q.id = 1 and q.durum = 'gonderildi';
  if v_s is null then return jsonb_build_object('durum','yanıt yok'); end if;
  if v_s <> 200 or left(v_c,1) <> '[' then update vix_istek set durum = 'hata' where id = 1; return jsonb_build_object('durum','hata','http',v_s); end if;
  with e as (select (x->>'date')::date d, (x->>'close')::numeric c from jsonb_array_elements(v_c::jsonb) x where (x->>'close') is not null),
       eski as (select e.d, m.value from e left join macro_series m on m.series_code = 'VIXCLS' and m.date = e.d),
       up as (insert into macro_series(series_code, date, value) select 'VIXCLS', d, c from e
              on conflict (series_code, date) do update set value = excluded.value where macro_series.value is distinct from excluded.value
              returning date)
  select count(*) filter (where eski.value is null), count(*) filter (where eski.value is not null) into n_yeni, n_deg
  from up join eski on eski.d = up.date;
  update vix_istek set durum = 'bitti' where id = 1;
  if n_deg > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'makro', 'VIXCLS', 'VIX geçmiş kapanış değişti (EODHD)', jsonb_build_object('degisen', n_deg), 'macro_series güncellendi', 'gece işi', 'kontrol');
  end if;
  return jsonb_build_object('durum','ok','yeni',n_yeni,'degisen',n_deg);
end $function$;
