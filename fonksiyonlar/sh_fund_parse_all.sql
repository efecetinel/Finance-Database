CREATE OR REPLACE FUNCTION public.sh_fund_parse_all()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; v_t int := 0;
begin
 for r in select j.k from sh_jobs j where j.k like 'fd_%' and j.status='ok' and not exists (select 1 from sh_fund_done d where d.k=j.k) order by j.k loop
   v_t := v_t + sh_fund_parse(r.k);
   insert into sh_fund_done values (r.k);
 end loop;
 return v_t;
end $function$;
