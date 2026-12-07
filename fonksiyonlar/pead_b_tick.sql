CREATE OR REPLACE FUNCTION public.pead_b_tick()
 RETURNS text
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare c record;
begin
 select * into c from pead_bq where not done order by tier,y limit 1;
 if not found then return 'bitti'; end if;
 insert into pead_car
 with e as (
   select x.*, (select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base) i0
   from pead_px2 x join pead_ev p on p.id=x.id where x.tier=c.tier and p.year=c.y and x.ds is not null),
 e2 as (select e.*, p.eps_actual, p.eps_estimate, p.src from e join pead_ev p on p.id=e.id where e.i0>=3 and e.i0+1<=array_length(e.ds,1)),
 k as (
   select e2.id, e2.tier, e2.ds[e2.i0] d0, e2.eps_actual, e2.eps_estimate, e2.raw[e2.i0-1] p_1, e2.src,
     e2.px[e2.i0+1]/e2.px[e2.i0-2]-1 - (b1.idx/bm2.idx-1) ear,
     g.k, e2.px[e2.i0+1+g.k]/e2.px[e2.i0+1]-1 - (bk.idx/b1.idx-1) car
   from e2
   join pead_bidx bm2 on bm2.tier=e2.tier and bm2.date=e2.ds[e2.i0-2]
   join pead_bidx b1 on b1.tier=e2.tier and b1.date=e2.ds[e2.i0+1]
   cross join lateral generate_series(1, least(59, array_length(e2.ds,1)-e2.i0-1)) g(k)
   join pead_bidx bk on bk.tier=e2.tier and bk.date=e2.ds[e2.i0+1+g.k])
 select id, tier, d0, eps_actual, eps_estimate, p_1, src, ear, array_agg(car order by k) from k group by 1,2,3,4,5,6,7,8
 on conflict (id) do nothing;
 update pead_bq set done=true where tier=c.tier and y=c.y;
 return c.tier||' '||c.y;
end $function$;
