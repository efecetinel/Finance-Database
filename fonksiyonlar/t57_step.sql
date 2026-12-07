CREATE OR REPLACE FUNCTION public.t57_step()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$ declare yy int; begin
 select y into yy from t57_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t57_year(yy); delete from t57_todo where y=yy; return 1; end $function$;
