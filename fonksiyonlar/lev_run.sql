CREATE OR REPLACE FUNCTION public.lev_run(p_code text, p_start date)
 RETURNS TABLE(date date, px numeric, inpos boolean, r_strat numeric, r_bh numeric, trade boolean)
 LANGUAGE plpgsql
AS $function$
declare r record; v_in boolean := false; v_prev numeric; v_pos_next boolean := false; v_r10 numeric; v_r1m numeric; v_tr boolean;
begin
 for r in select p.date, p.adj,
     p.adj / lag(p.adj,10) over (order by p.date) - 1 r10,
     p.adj / (select q.adj from lev_px q where q.code=p_code and q.date <= (p.date - interval '1 month')::date order by q.date desc limit 1) - 1 r1m
   from lev_px p where p.code=p_code order by p.date loop
   if v_prev is not null and r.date >= p_start then
     -- return today with position decided yesterday
     date := r.date; px := r.adj; inpos := v_in; r_bh := r.adj/v_prev-1;
     r_strat := case when v_in then r.adj/v_prev-1 else 0.02/252 end;
     -- decide at today's close
     v_tr := false;
     if not v_in and r.r10 > 0 and r.r1m > 0 then v_in := true; v_tr := true;
     elsif v_in and r.r10 < -0.03 and r.r1m < 0 then v_in := false; v_tr := true; end if;
     if v_tr then r_strat := (1+r_strat)*(1-0.002)-1; end if;
     trade := v_tr;
     return next;
   end if;
   v_prev := r.adj;
 end loop;
end $function$;
