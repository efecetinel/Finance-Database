CREATE OR REPLACE FUNCTION public.tr_gece_fire(p_kind text, p_part integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare ids bigint[];
begin
  select array_agg(id) into ids from symbols
  where market='BIST hisse' and last_date >= current_date - 15 and id % 3 = p_part;
  if ids is null then return 0; end if;
  return tr_fetch_fire(p_kind, ids, (current_date - case p_kind when 'splits' then 10 when 'divs' then 30 else 7 end)::text);
end $function$;
