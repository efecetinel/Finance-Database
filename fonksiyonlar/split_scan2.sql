CREATE OR REPLACE FUNCTION public.split_scan2(p bigint)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  delete from split_scan2_res where symbol_id=p;
  insert into split_scan2_res
  with b as (
    select date, close c, lag(close) over w pc, lead(close) over w nc,
      avg(ln(close)) over (order by date rows between 5 preceding and 1 preceding) pre,
      avg(ln(close)) over (order by date rows between current row and 4 following) post
    from daily_bars where symbol_id=p and close>0 and date>='2000-01-01' window w as (order by date)),
  cand as (
    select date, ln(c/pc) j, post-pre sh from b
    where pc>0 and abs(ln(c/pc))>0.4 and abs(post-pre)>0.4 and sign(post-pre)=sign(ln(c/pc)) and abs((post-pre)-ln(c/pc))<0.3
      and not (nc is not null and abs(ln(nc/pc))<0.15)),
  src as (
    select date d, factor f, 'biz' s from corp_splits where symbol_id=p and kind='split'
    union all select av_d, av_f, 'av' from pilot_cmp where symbol_id=p and av_d is not null),
  m as (
    select c.*, (select s.f||'|'||s.s from src s where abs(s.d-c.date)<=5 and s.f>0 and s.f<>1
                  and abs(c.j + ln(s.f)) < greatest(0.35*abs(ln(s.f)),0.15) order by abs(c.j+ln(s.f)) limit 1) hit
    from cand c)
  select p, date, j, sh, split_part(hit,'|',1)::float8, split_part(hit,'|',2),
    case when hit is not null then 'kaynaklı'
         when exists (select 1 from unnest(array[1.5,2,2.5,3,4,5,6,7,8,10,12,15,20,25,30,35,40,50,60,75,80,100,150,200,250,500,1000]::float8[]) k where abs(abs(j)-ln(k))<0.15) then 'standart oran, kaynaksız'
         else 'açıklanamayan' end
  from m;
end $function$;
