CREATE OR REPLACE FUNCTION public.ds_grup_kur(p_bas date DEFAULT '2026-01-01'::date)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into ds_grup (tier, d, r, n)
  with m as (select u.permaticker, u.tier, u.rank_date,
               coalesce(lead(u.rank_date) over (partition by u.permaticker order by u.year), '9999-12-31') sonraki_yil, u.cikis, u.year
             from us_univ u),
  yil as (select year, rank_date, lead(rank_date) over (order by year) bit from (select distinct year, rank_date from us_univ) z),
  uye as (select u.permaticker, u.tier, y.rank_date bas, coalesce(y.bit, '9999-12-31') bit, u.cikis
          from us_univ u join yil y on y.year=u.year where coalesce(y.bit,'9999-12-31') > p_bas),
  p as (select s.permaticker, s.date, s.closeadj / lag(s.closeadj) over (partition by s.permaticker order by s.date) - 1 g
        from sh_sep s where s.date >= p_bas - 10 and s.closeadj > 0 and s.permaticker in (select permaticker from uye))
  select x.tier, p.date, avg(p.g), count(*)
  from p join uye x on x.permaticker=p.permaticker and p.date > x.bas and p.date <= x.bit and (x.cikis is null or p.date < x.cikis)
  where p.date >= p_bas and p.g is not null
  group by 1,2
  on conflict (tier, d) do update set r=excluded.r, n=excluded.n;
  get diagnostics n = row_count; return n;
end $function$;
