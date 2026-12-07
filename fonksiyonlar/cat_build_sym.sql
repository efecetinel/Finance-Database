CREATE OR REPLACE FUNCTION public.cat_build_sym(p bigint, p_spy boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_ph jsonb; v_co jsonb; v_sh jsonb;
begin
  v_sh := sharp_series(p, 2);
  insert into cat_sharp_ev select p, (x->>0)::date, x->>8, (x->>7)::numeric from jsonb_array_elements(v_sh) x
   where x->>8 is not null and (p_spy or exists (select 1 from sp500_periods m where m.symbol_id=p and (x->>0)::date between m.date_from and coalesce(m.date_to,'2099-01-01')))
   on conflict do nothing;
  if p_spy then return; end if;
  v_ph := phase_series(p);
  insert into cat_phase_ev
  with r as (select (x->>0)::date t, x->>7 fz, row_number() over () i from jsonb_array_elements(v_ph) x),
  g as (select r.*, r.i - row_number() over (partition by r.fz order by r.i) grp from r where r.fz is not null),
  seg as (select g.fz, min(g.t) s, max(g.t) e, count(*) w, max(g.i) mi from g group by g.fz, g.grp)
  select p, seg.fz, seg.s, seg.e, seg.w, seg.mi = (select max(i) from r) from seg
   where exists (select 1 from sp500_periods m where m.symbol_id=p and seg.s between m.date_from and coalesce(m.date_to,'2099-01-01'))
  on conflict do nothing;
  v_co := cons_series(p, 60, 4, 2);
  insert into cat_cons_ev
  with r as (select (x->>0)::date t, x->>7 ev, (x->>8)::int box, row_number() over () i from jsonb_array_elements(v_co) x),
  b as (select r.box, min(r.t) s, max(r.t) e, count(*) n, max(r.i) mi from r where r.box is not null group by r.box)
  select p, b.s, b.e, nx.t, case when nx.ev in ('up','down') then nx.ev end, b.n from b left join r nx on nx.i=b.mi+1
   where exists (select 1 from sp500_periods m where m.symbol_id=p and b.s between m.date_from and coalesce(m.date_to,'2099-01-01'))
  on conflict do nothing;
end $function$;
