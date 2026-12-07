CREATE OR REPLACE FUNCTION public.lev_run2(p_code text, p_sig text, p_start date, p_m21 boolean, p_next boolean)
 RETURNS TABLE(date date, inpos boolean, r_strat numeric, r_bh numeric, trade boolean)
 LANGUAGE plpgsql
AS $function$
declare r record; v_in boolean := false; v_pend boolean := null; v_prev numeric; v_want boolean;
begin
 for r in select p.date, p.adj, s.r10, case when p_m21 then s.r21 else s.rcal end r1m from lev_sig p join lev_sig s on s.code=p_sig and s.date=p.date
   where p.code=p_code order by p.date loop
   if v_prev is not null and r.date >= p_start then
     date := r.date; r_bh := r.adj/v_prev-1; inpos := v_in; trade := false;
     r_strat := case when v_in then r.adj/v_prev-1 else 0.02/252 end;
     if p_next and v_pend is not null then v_in := v_pend; v_pend := null; r_strat := (1+r_strat)*(1-0.002)-1; trade := true; end if;
     v_want := v_in;
     if not v_in and r.r10 > 0 and r.r1m > 0 then v_want := true;
     elsif v_in and r.r10 < -0.03 and r.r1m < 0 then v_want := false; end if;
     if v_want <> v_in and v_pend is null then
       if p_next then v_pend := v_want; else v_in := v_want; r_strat := (1+r_strat)*(1-0.002)-1; trade := true; end if;
     end if;
     return next;
   end if;
   v_prev := r.adj;
 end loop;
end $function$;
