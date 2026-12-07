CREATE OR REPLACE FUNCTION public.tests_set_no()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  update strategies set no=(select coalesce(max(no),0)+1 from strategies where coalesce(kind,'test')='test')
   where id=new.strategy_id and no is null and coalesce(kind,'test')='test';
  return new;
end $function$;
