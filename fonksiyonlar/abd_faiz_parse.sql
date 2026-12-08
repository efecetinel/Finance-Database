CREATE OR REPLACE FUNCTION public.abd_faiz_parse(p_kaynak text, p_content text)
 RETURNS TABLE(kod text, tarih date, deger real)
 LANGUAGE sql
 IMMUTABLE
AS $function$
  with hdr as (select string_to_array(replace(split_part(p_content, E'\n', 1), '"', ''), ',') h),
  csv as (select string_to_array(line, ',') f from regexp_split_to_table(p_content, E'\n') line where line ~ '^\d{2}/\d{2}/\d{4},'),
  nom(ad, kod) as (values ('1 Mo','DGS1MO'),('3 Mo','DGS3MO'),('6 Mo','DGS6MO'),('1 Yr','DGS1'),('2 Yr','DGS2'),('3 Yr','DGS3'),('5 Yr','DGS5'),('7 Yr','DGS7'),('10 Yr','DGS10'),('20 Yr','DGS20'),('30 Yr','DGS30')),
  reel(ad, kod) as (values ('5 YR','DFII5'),('10 YR','DFII10'))
  select n.kod, to_date(c.f[1], 'MM/DD/YYYY'), c.f[array_position(hdr.h, n.ad)]::real
    from csv c, hdr, nom n
   where p_kaynak = 'hazine_nominal' and array_position(hdr.h, n.ad) is not null and c.f[array_position(hdr.h, n.ad)] ~ '^-?[0-9]+(\.[0-9]+)?$'
  union all
  select r.kod, to_date(c.f[1], 'MM/DD/YYYY'), c.f[array_position(hdr.h, r.ad)]::real
    from csv c, hdr, reel r
   where p_kaynak = 'hazine_reel' and array_position(hdr.h, r.ad) is not null and c.f[array_position(hdr.h, r.ad)] ~ '^-?[0-9]+(\.[0-9]+)?$'
  union all
  select 'DFF', (e->>'effectiveDate')::date, (e->>'percentRate')::real
    from jsonb_array_elements(case when p_kaynak = 'nyfed_effr' then p_content::jsonb -> 'refRates' else '[]'::jsonb end) e
   where e->>'type' = 'EFFR' and e->>'percentRate' is not null
  union all
  select substr(p_kaynak, 6), (e->>'date')::date, (e->>'value')::real
    from jsonb_array_elements(case when p_kaynak like 'fred:%' then p_content::jsonb -> 'observations' else '[]'::jsonb end) e
   where e->>'value' ~ '^-?[0-9]+(\.[0-9]+)?$'
$function$;
