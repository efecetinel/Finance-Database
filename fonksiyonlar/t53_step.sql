CREATE OR REPLACE FUNCTION public.t53_step()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$ declare yy int; begin
 select y into yy from t53_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t53_year(yy); delete from t53_todo where y=yy; return 1; end $function$;
