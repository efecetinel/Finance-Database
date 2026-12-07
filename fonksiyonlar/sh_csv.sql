CREATE OR REPLACE FUNCTION public.sh_csv(line text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select array_agg(case when m[1] like '"%' then replace(substr(m[1],2,length(m[1])-2),'""','"') else m[1] end order by o)
 from regexp_matches(line, '(?:^|,)("(?:[^"]|"")*"|[^,]*)', 'g') with ordinality t(m,o) $function$;
