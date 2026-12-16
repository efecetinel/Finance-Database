CREATE OR REPLACE FUNCTION public.ipo_getiri_yenile()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  with p as (select i.pazar, i.anahtar, i.ilk_kapanis, i.arz_fiyati, s.rn, s.v
             from public.ipo i
             cross join lateral (select row_number() over (order by d) rn, v from (
                select date d, closeadj::numeric v from public.sh_sep where i.pazar='US' and permaticker=i.anahtar and date >= i.ilk_islem
                union all select date, (close*adj_factor)::numeric from public.daily_bars where i.pazar='TR' and symbol_id=i.anahtar and date >= i.ilk_islem) z order by d limit 253) s
             where (i.getiri_1a is null or i.getiri_3a is null or i.getiri_1y is null) and i.ilk_islem is not null and i.arz_fiyati > 0),
  g as (select pazar, anahtar,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=22) / nullif(max(v) filter (where rn=1),0) - 1, 4) g1,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=64) / nullif(max(v) filter (where rn=1),0) - 1, 4) g3,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=253) / nullif(max(v) filter (where rn=1),0) - 1, 4) g12
        from p group by 1,2),
  u as (update public.ipo i set getiri_1a=coalesce(i.getiri_1a,g.g1), getiri_3a=coalesce(i.getiri_3a,g.g3), getiri_1y=coalesce(i.getiri_1y,g.g12), guncelleme=now()
        from g where i.pazar=g.pazar and i.anahtar=g.anahtar
          and (i.getiri_1a is distinct from coalesce(i.getiri_1a,g.g1) or i.getiri_3a is distinct from coalesce(i.getiri_3a,g.g3) or i.getiri_1y is distinct from coalesce(i.getiri_1y,g.g12)) returning 1)
  select count(*) into v_n from u;
  return v_n;
end $function$;
