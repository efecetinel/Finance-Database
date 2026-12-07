CREATE OR REPLACE FUNCTION public.base_label_feat_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; p jsonb; b jsonb;
begin
 delete from base_label_feat;
 for s in select * from base_label_sample loop
  p := phase_series(s.symbol_id,2,2); b := base_series(s.symbol_id,20,6,2,3);
  insert into base_label_feat values (s.ord,
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date < s.end_d order by (x->>0)::date desc limit 1),
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date < s.end_d - 56 order by (x->>0)::date desc limit 1),
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date <= s.start_d order by (x->>0)::date desc limit 1),
   (select (x->>11)::float8 from jsonb_array_elements(b) x where (x->>0)::date = s.start_d),
   (s.end_d - s.start_d)/7,
   (select (x->>5)::float8/(x->>6)::float8 - 1 from jsonb_array_elements(b) x where (x->>0)::date = s.start_d));
 end loop;
end $function$;
