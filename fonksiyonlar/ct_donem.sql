CREATE OR REPLACE FUNCTION public.ct_donem(p_t text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare s text := lower(regexp_replace(left(coalesce(p_t,''), 5000), '\s+', ' ', 'g'));
  v_q text; v_qp int; v_e text; m text[]; p int;
  pa constant text := '(first|second|third|fourth) (?:fiscal )?quarter(?: of| and full| and fiscal| and)?(?: fiscal)?(?: full)?(?: year)?,? ((?:19|20)[0-9][0-9])\M';
  pb constant text := '\m(?:fiscal )?(?:year )?((?:19|20)[0-9][0-9]) (first|second|third|fourth) quarter';
  pc constant text := '\mq([1-4]) (?:fiscal )?(?:year )?((?:19|20)[0-9][0-9])\M';
  pe constant text := '(?:months|quarter|period|year) ended (january|february|march|april|may|june|july|august|september|october|november|december) [0-9]{1,2},? ((?:19|20)[0-9][0-9])';
  qn constant jsonb := '{"first":1,"second":2,"third":3,"fourth":4}';
  mn constant jsonb := '{"january":1,"february":2,"march":3,"april":4,"may":5,"june":6,"july":7,"august":8,"september":9,"october":10,"november":11,"december":12}';
begin
  p := regexp_instr(s, pa);
  if p > 0 then m := regexp_match(s, pa); v_q := 'Q'||(qn->>m[1])||'/'||m[2]; v_qp := p; end if;
  p := regexp_instr(s, pb);
  if p > 0 and (v_qp is null or p < v_qp) then m := regexp_match(s, pb); v_q := 'Q'||(qn->>m[2])||'/'||m[1]; v_qp := p; end if;
  p := regexp_instr(s, pc);
  if p > 0 and (v_qp is null or p < v_qp) then m := regexp_match(s, pc); v_q := 'Q'||m[1]||'/'||m[2]; v_qp := p; end if;
  m := regexp_match(s, pe);
  if m is not null then v_e := 'E'||m[2]||'-'||lpad(mn->>m[1],2,'0'); end if;
  return coalesce(v_q,'')||'|'||coalesce(v_e,'');
end $function$;
