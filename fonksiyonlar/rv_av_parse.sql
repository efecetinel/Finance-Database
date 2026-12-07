CREATE OR REPLACE FUNCTION public.rv_av_parse()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  update rv_av a set av_adv = s.adv, av_n = s.n from (
    select a2.symbol_id, a2.year, avg(l.c*l.v) adv, count(*) n from rv_av a2
    join net._http_response h on h.id=a2.req and h.status_code=200
    join rv_chk r on r.symbol_id=a2.symbol_id and r.year=a2.year
    cross join lateral (select split_part(x,',',1)::date d, split_part(x,',',5)::float8 c, split_part(x,',',6)::float8 v
        from unnest(string_to_array(replace(h.content, E'\r',''), E'\n')) x where x ~ '^\d{4}-\d\d-\d\d,') l0
    cross join lateral (select l0.*) l
    where l.d <= r.rank_date and l.d > r.rank_date - 40
      and l.d in (select z.date from daily_bars z where z.symbol_id=a2.symbol_id and z.date<=r.rank_date and z.date>r.rank_date-40 order by z.date desc limit 20)
    group by a2.symbol_id, a2.year) s
  where a.symbol_id=s.symbol_id and a.year=s.year and a.av_adv is null;
  get diagnostics n=row_count; return n;
end $function$;
