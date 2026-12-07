CREATE OR REPLACE FUNCTION public.evds_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; res jsonb := '{}'; v_n int;
begin
  for r in select q.series_code sc, q.bas, q.at, h.status_code, h.content from evds_istek q
           left join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' order by q.series_code, q.bas loop
    if r.status_code = 200 and r.content like '{%"items"%' then
      with e as (select x from jsonb_array_elements((r.content::jsonb)->'items') x),
      v as (select case when x->>'Tarih' ~ '^\d{2}-\d{2}-\d{4}$' then to_date(x->>'Tarih', 'DD-MM-YYYY')
                        when x->>'Tarih' ~ '^\d{4}-\d{1,2}$' then to_date(x->>'Tarih'||'-01', 'YYYY-MM-DD') end d,
                   nullif(x->>replace(r.sc, '.', '_'), '')::numeric val from e)
      insert into macro_series(series_code, date, value)
      select r.sc, d, val from v where d is not null and val is not null
      on conflict (series_code, date) do update set value = excluded.value where macro_series.value is distinct from excluded.value;
      get diagnostics v_n = row_count;
      update evds_istek set durum = 'ok', n = v_n where series_code = r.sc and bas = r.bas;
      res := res || jsonb_build_object(r.sc, coalesce((res->>r.sc)::int, 0) + v_n);
    elsif r.status_code is null and r.at > now() - interval '10 minutes' then
      null;
    else
      update evds_istek set durum = 'hata '||coalesce(r.status_code::text, 'yanıtsız')||' '||left(coalesce(r.content,''), 100) where series_code = r.sc and bas = r.bas;
      res := res || jsonb_build_object(r.sc||' '||r.bas, 'hata '||coalesce(r.status_code::text, 'yanıtsız'));
    end if;
  end loop;
  if exists (select 1 from jsonb_each(res) where value::text <> '0') then
    insert into veri_log(kapsam, sorun, kanit, islem, gerekce, durum)
    values ('TR', 'EVDS yenilemesi (USDTRY, TÜFE)', res, 'macro_series upsert', 'gece işi', 'tamam');
  end if;
  return res;
end $function$;
