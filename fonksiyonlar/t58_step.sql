CREATE OR REPLACE FUNCTION public.t58_step()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$ declare yy int; begin
 select y into yy from t58_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t58_year(yy); delete from t58_todo where y=yy; return 1; end $function$;
