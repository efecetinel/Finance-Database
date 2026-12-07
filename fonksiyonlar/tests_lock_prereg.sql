CREATE OR REPLACE FUNCTION public.tests_lock_prereg()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF OLD.result_at IS NOT NULL AND (
     NEW.strategy_id IS DISTINCT FROM OLD.strategy_id OR NEW.seq IS DISTINCT FROM OLD.seq OR
     NEW.stage IS DISTINCT FROM OLD.stage OR NEW.kind IS DISTINCT FROM OLD.kind OR
     NEW.parent_test_id IS DISTINCT FROM OLD.parent_test_id OR
     NEW.definition IS DISTINCT FROM OLD.definition OR NEW.universe IS DISTINCT FROM OLD.universe OR
     NEW.period_start IS DISTINCT FROM OLD.period_start OR NEW.period_end IS DISTINCT FROM OLD.period_end OR
     NEW.holdout_start IS DISTINCT FROM OLD.holdout_start OR NEW.holdout_end IS DISTINCT FROM OLD.holdout_end OR
     NEW.groups IS DISTINCT FROM OLD.groups OR NEW.measure IS DISTINCT FROM OLD.measure OR
     NEW.horizons IS DISTINCT FROM OLD.horizons OR NEW.costs IS DISTINCT FROM OLD.costs OR
     NEW.outlier_rule IS DISTINCT FROM OLD.outlier_rule OR NEW.prediction IS DISTINCT FROM OLD.prediction OR
     NEW.decision_rule IS DISTINCT FROM OLD.decision_rule OR NEW.prereg_at IS DISTINCT FROM OLD.prereg_at
  ) THEN
    RAISE EXCEPTION 'Sonuç girilmiş testin ön kayıt alanları değiştirilemez';
  END IF;
  RETURN NEW;
END $function$;
