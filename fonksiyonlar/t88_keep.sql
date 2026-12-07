CREATE OR REPLACE FUNCTION public.t88_keep(uu text)
 RETURNS TABLE(symbol_id integer, d date)
 LANGUAGE plpgsql
AS $function$
declare r record; ls int:=-1; lrn int:=-100;
begin
 for r in select t.symbol_id, t.d, x.td from t88_tr t join t88_td x on x.d=t.d where t.u=uu order by t.symbol_id, t.d loop
  if r.symbol_id<>ls or r.td-lrn>5 then symbol_id:=r.symbol_id; d:=r.d; return next; ls:=r.symbol_id; lrn:=r.td; end if;
 end loop;
end $function$;
