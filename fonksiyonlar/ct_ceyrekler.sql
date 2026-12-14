CREATE OR REPLACE FUNCTION public.ct_ceyrekler(p_d0d date)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$ select array_agg(to_char(q,'YYYY')||'Q'||extract(quarter from q) order by o)
    from (select (date_trunc('quarter', p_d0d) - interval '1 day' + make_interval(months => 3*k))::date q, o
          from unnest(array[0,-1,1,-2,2,-3,3]) with ordinality u(k,o)) x $function$;
