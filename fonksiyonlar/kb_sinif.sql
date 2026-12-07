CREATE OR REPLACE FUNCTION public.kb_sinif(p_metin text, OUT o_guidance text, OUT o_tur text, OUT o_cumle text)
 RETURNS record
 LANGUAGE plpgsql
 STABLE
AS $function$
declare t text; p int; s text[]; n int; i int; j int; x text; ctx text; v_rank int; v_best int := 0; v_g text; v_c text; v_ci int; v_ctx text; v_tx text; a numeric[]; v_teyit boolean;
  gw text := '(guidance|outlook|forecasts?|financial targets?)\M';
  met_c text := '\m(revenues?|net sales|sales)\M'; met_k text := '\m(ebitda|eps|earnings|net income|net loss|operating income|operating loss|margins?|per (diluted |basic )?share)\M';
begin
  o_guidance := 'yok';
  if p_metin is null then return; end if;
  t := E'\n' || p_metin || E'\n';
  p := (select min(z.pos) from (select position(m[1] in t) pos from regexp_matches(t, E'(\n[^\n]{0,60}(forward[- ]looking (statements?|information)|safe harbor)[^\n]{0,60}\n)', 'gi') m) z where z.pos > 200);
  if p is not null then t := left(t, p); end if;
  s := array(select trim(y) from regexp_split_to_table(t, E'\n|(?<=[.;!?])\\s+(?=[A-Z•(])') with ordinality u(y, k) where trim(y) <> '' order by k);
  n := coalesce(array_length(s,1),0);

  for i in 1..n loop
    x := s[i];
    if x !~* '(guidance|outlook|forecasts?\M|expects?|expected|financial targets?)' or x ~* 'forward[- ]looking' then continue; end if;
    if x ~* '(not (be )?provid(e|ing)|no longer provid|withdr(ew|awn|aw)|suspend(ed|s)?|will not (provide|issue)|does not provide)[^.]{0,40}(guidance|outlook|forecast)' then continue; end if;
    ctx := array_to_string(s[i:least(i+4,n)], ' ');
    v_g := null; v_tx := x;
    v_teyit := x ~* ('\m(reaffirm(s|ed|ing)?|reiterat(e|es|ed|ing)|maintain(s|ed|ing)?|confirm(s|ed|ing)?|unchanged)\M[^.]{0,100}\m' || gw)
            or x ~* (gw || '[^.]{0,80}\m(unchanged|reaffirmed|reiterated|maintained|confirmed)\M')
            or (x ~* '\mcontinu(e|es|ed) to expect' and x ~ '(\$\s?\d|\d\s?%)');
    a := public.kb_aralik(x);
    if coalesce(array_length(a,1),0) = 4 and x ~* '\m(revenues?|net sales|sales|ebitda|eps|earnings|net income|operating income|per (diluted |basic )?share)\M'
       and x ~* '(previous(ly)?|prior)[^.]{0,40}(guidance|outlook|forecast|range|expect)|(guidance|outlook|forecast)[^.]{0,40}(previous(ly)?|prior)|from (its |the )?(previous|prior)' then
      if a[1] >= a[3] and a[2] >= a[4] and (a[1] > a[3] or a[2] > a[4]) then v_g := 'yukseltti';
      elsif a[1] <= a[3] and a[2] <= a[4] and (a[1] < a[3] or a[2] < a[4]) then v_g := 'dusurdu'; end if;
    end if;
    if v_g is null and (x ~* ('(?<!%)(?<!% )(?<! a )(?<! an )\m(rais(e|es|ed|ing)|increas(es|ed|ing)|lift(s|ed|ing)?|boost(s|ed|ing)?|upwards?|upwardly)\M(?!\s+(in|of)\M)[^.]{0,100}\m' || gw)
                        or x ~* (gw || '[^.]{0,60}\m(raised|increased) to'))
       and x !~* 'represent(s|ing|ed)?\s+an?\s[^.]{0,40}increase'
       and x !~* (gw || '[^.]{0,80}(increase|growth) (of|from|over|compared)[^.]{0,40}(prior|last|previous) (fiscal )?year') then
      v_g := 'yukseltti'; v_tx := coalesce(substring(x from '(?i)((rais|increas|lift|boost|upward).*)'), x);
    end if;
    if v_g is null and (x ~* ('\m(lower(s|ed|ing)?|reduc(e|es|ed|ing)|cut(s|ting)?|downward(ly)?)\M[^.]{0,100}\m' || gw) or x ~* ('\mreduction in [^.]{0,60}\m' || gw)) then
      v_g := 'dusurdu'; v_tx := coalesce(substring(x from '(?i)((lower|reduc|cut|downward).*)'), x);
    end if;
    if v_g is null and not v_teyit and (x ~* ('\m(revis(e|es|ed|ing)|updat(e|es|ed|ing))\M[^.]{0,100}\m' || gw) or x ~* (gw || '[^.]{0,40}\m(revised|updated)\M')) then v_g := 'guncelledi'; end if;
    if v_g is null and v_teyit then v_g := 'teyit'; end if;
    if v_g is null and ((x ~* gw and x ~ '(\$\s?\d|\d\s?%|\d\.\d)')
                        or x ~* '\m(expects?|expected)\M[^.]{0,120}(revenue|sales|ebitda|eps|earnings|net income)[^.]{0,80}(\$\s?\d|\d\s?%)'
                        or x ~* '\mprovid(es|ing) (its |the following )?(financial )?(guidance|outlook)'
                        or (char_length(x) <= 120 and x !~ '\.\s*$' and x ~* gw and (ctx ~ '(\$\s?\d|\d\s?%)' or (ctx ~ '\d' and ctx ~* '\m(expects?|anticipates?|estimates?|range|approximately|projects?)\M')))) then v_g := 'var'; end if;
    if v_g is null then continue; end if;
    -- yalnız gider/yatırım kalemi değişen satır yön sayılmaz
    if v_g in ('yukseltti','dusurdu') and x ~* '\m(expenses?|costs?|opex|capex|capital expenditures?|spending)\M'
       and x !~* '\m(revenues?|net sales|sales|ebitda|eps|earnings|net income|operating income|margins?|per (diluted |basic )?share)\M' then v_g := 'guncelledi'; end if;
    if v_g in ('yukseltti','dusurdu') then
      v_tx := regexp_replace(v_tx, '(?i)(,?\s*(while|and|but)\s+)?(reiterat|reaffirm|maintain|confirm).*$', '');
    end if;
    v_rank := case v_g when 'yukseltti' then 5 when 'dusurdu' then 4 when 'guncelledi' then 3 when 'teyit' then 2 else 1 end;
    if v_rank > v_best then v_best := v_rank; o_guidance := v_g; v_c := x; v_ci := i; v_ctx := case when v_tx ~* (met_c||'|'||met_k) then v_tx else ctx end; end if;
  end loop;

  if v_best > 0 then
    o_cumle := left(v_c, 300);
    if o_guidance in ('yukseltti','dusurdu') then
      if v_ctx !~* (met_c||'|'||met_k) then
        for j in v_ci+1..n loop
          if char_length(s[j]) <= 80 and s[j] ~* gw and s[j] !~ '\.\s*$' then v_ctx := array_to_string(s[j:least(j+8,n)], ' '); exit; end if;
        end loop;
      end if;
      o_tur := nullif(concat_ws('+', case when v_ctx ~* met_c then 'ciro' end, case when v_ctx ~* met_k then 'kar' end), '');
    end if;
  end if;
end $function$;
