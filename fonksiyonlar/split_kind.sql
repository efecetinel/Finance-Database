CREATE OR REPLACE FUNCTION public.split_kind(p_ratio text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when a = 1 or b = 1 or (a/g <= 20 and b/g <= 20) then 'split' else 'spin-off' end
  from (select round(split_part(p_ratio,'/',1)::numeric)::int a, round(split_part(p_ratio,'/',2)::numeric)::int b) x,
       lateral (select gcd(x.a, x.b) g) y $function$;
