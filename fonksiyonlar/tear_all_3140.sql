CREATE OR REPLACE FUNCTION public.tear_all_3140()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare n text := 'Strateji: sinyal başına sermayenin 1/30''u, en fazla 30 pozisyon, 60 işlem günü; gidiş-dönüş maliyet dahil. Benchmark: ';
begin
 perform tear_make(153,'micro_L_f_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(154,'micro_S_f_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(155,'small_L_f_60_0.005','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(156,'small_S_f_60_0.005','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(157,'mid_L_f_60_0.002','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(158,'mid_S_f_60_0.002','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(159,'micro_L_r2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(160,'micro_L_s1.5_60_0.01','micro_L_s1_60_0.01','Eşit pozisyon (aynı sinyaller)', n||'aynı sinyallerde eşit pozisyon.');
 perform tear_make(161,'micro_L_h2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(162,'micro_L_a2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 insert into runner_settings(key,value,updated_at) values('tear_3140_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
