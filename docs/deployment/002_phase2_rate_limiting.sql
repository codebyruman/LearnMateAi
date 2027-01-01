-- ============================================================================
-- LearnMate AI — Supabase Phase 2, Step 2.4: Per-User API Rate Limiting
-- Target Project : learnmate-ai-app (South Asia / Mumbai, Free Plan)
-- Compatibility  : PostgreSQL 15+ / Supabase SQL Editor (Idempotent, Additive)
-- Phase 1 Impact : None (does not alter any Phase 1 table, index, or RPC)
-- Security Model : auth.uid()-scoped quotas; zero direct client writes
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. RATE-LIMIT COUNTER TABLE
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.api_rate_limits (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  bucket TEXT NOT NULL CHECK (bucket ~ '^[a-z0-9_:-]{1,64}$'),
  window_start TIMESTAMPTZ NOT NULL,
  window_seconds INTEGER NOT NULL CHECK (window_seconds BETWEEN 1 AND 604800),
  expires_at TIMESTAMPTZ NOT NULL,
  request_count INTEGER NOT NULL DEFAULT 1 CHECK (request_count >= 1),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, bucket, window_start),
  CONSTRAINT chk_api_rate_limits_window_bounds CHECK (expires_at > window_start)
);

CREATE INDEX IF NOT EXISTS idx_api_rate_limits_user_expires
  ON public.api_rate_limits (user_id, expires_at);

-- ----------------------------------------------------------------------------
-- 2. STRICT ROW LEVEL SECURITY & PRIVILEGES
-- ----------------------------------------------------------------------------
-- Authenticated mobile/web clients possess SUPABASE_ANON_KEY + their own JWT.
-- Allowing direct DELETE/UPDATE via PostgREST would let a client wipe their own
-- counters and bypass Gemini API quotas. Therefore authenticated callers receive
-- read-only SELECT access to their own rows, while all counter mutations occur
-- exclusively through the hardened public.consume_rate_limit() RPC.
ALTER TABLE public.api_rate_limits ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.api_rate_limits FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.api_rate_limits TO authenticated;

DROP POLICY IF EXISTS "api_rate_limits_select_own" ON public.api_rate_limits;
CREATE POLICY "api_rate_limits_select_own" ON public.api_rate_limits
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- 3. ATOMIC MULTI-WINDOW RATE-LIMIT RPC
-- ----------------------------------------------------------------------------
-- Uses SECURITY DEFINER strictly so clients cannot DELETE/PATCH their own rows
-- directly in public.api_rate_limits, while strictly enforcing:
--   1. Caller identity exclusively from auth.uid() (never caller-supplied UUID).
--   2. SET search_path = '' and schema-qualified public.api_rate_limits access.
--   3. Strict parameter bounds validation and zero dynamic SQL.
--   4. Atomic single-statement INSERT ... ON CONFLICT DO UPDATE per window inside
--      a subtransaction so concurrent requests never exceed max limits and failed
--      daily checks roll back burst increments cleanly.
CREATE OR REPLACE FUNCTION public.consume_rate_limit(
  p_bucket TEXT,
  p_max_requests INTEGER,
  p_window_seconds INTEGER,
  p_daily_max_requests INTEGER DEFAULT NULL,
  p_daily_window_seconds INTEGER DEFAULT 86400
)
RETURNS TABLE (
  allowed BOOLEAN,
  remaining INTEGER,
  retry_after_seconds INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := clock_timestamp();
  v_epoch BIGINT;

  v_burst_bucket TEXT;
  v_burst_start TIMESTAMPTZ;
  v_burst_expires TIMESTAMPTZ;
  v_burst_retry INTEGER;
  v_burst_count INTEGER;

  v_daily_bucket TEXT;
  v_daily_start TIMESTAMPTZ;
  v_daily_expires TIMESTAMPTZ;
  v_daily_retry INTEGER;
  v_daily_count INTEGER;

  v_remaining INTEGER;
  v_rejected_retry INTEGER := 1;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF p_bucket IS NULL OR p_bucket !~ '^[a-z0-9_-]{1,48}$' THEN
    RAISE EXCEPTION 'Invalid rate limit bucket identifier' USING ERRCODE = '22023';
  END IF;

  IF p_max_requests IS NULL OR p_max_requests < 1 OR p_max_requests > 10000 THEN
    RAISE EXCEPTION 'p_max_requests must be between 1 and 10000' USING ERRCODE = '22023';
  END IF;

  IF p_window_seconds IS NULL OR p_window_seconds < 1 OR p_window_seconds > 604800 THEN
    RAISE EXCEPTION 'p_window_seconds must be between 1 and 604800' USING ERRCODE = '22023';
  END IF;

  IF p_daily_max_requests IS NOT NULL THEN
    IF p_daily_max_requests < 1 OR p_daily_max_requests > 100000 THEN
      RAISE EXCEPTION 'p_daily_max_requests must be between 1 and 100000' USING ERRCODE = '22023';
    END IF;
    IF p_daily_window_seconds IS NULL
       OR p_daily_window_seconds < p_window_seconds
       OR p_daily_window_seconds > 604800 THEN
      RAISE EXCEPTION 'p_daily_window_seconds must be between p_window_seconds and 604800'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  v_epoch := FLOOR(EXTRACT(EPOCH FROM v_now))::BIGINT;

  v_burst_bucket := p_bucket || ':w' || p_window_seconds::TEXT;
  v_burst_start := to_timestamp((v_epoch / p_window_seconds) * p_window_seconds);
  v_burst_expires := v_burst_start + make_interval(secs => p_window_seconds);
  v_burst_retry := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_burst_expires - v_now)))::INTEGER);

  IF p_daily_max_requests IS NOT NULL THEN
    v_daily_bucket := p_bucket || ':d' || p_daily_window_seconds::TEXT;
    v_daily_start := to_timestamp((v_epoch / p_daily_window_seconds) * p_daily_window_seconds);
    v_daily_expires := v_daily_start + make_interval(secs => p_daily_window_seconds);
    v_daily_retry := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_daily_expires - v_now)))::INTEGER);
  END IF;

  -- Lazily clean up only expired windows belonging to the calling user.
  DELETE FROM public.api_rate_limits
  WHERE user_id = v_uid
    AND expires_at <= v_now;

  -- Subtransaction ensures burst + daily consumption is all-or-nothing.
  BEGIN
    INSERT INTO public.api_rate_limits AS rl (
      user_id, bucket, window_start, window_seconds, expires_at, request_count, updated_at
    )
    VALUES (
      v_uid, v_burst_bucket, v_burst_start, p_window_seconds, v_burst_expires, 1, v_now
    )
    ON CONFLICT (user_id, bucket, window_start) DO UPDATE
      SET request_count = rl.request_count + 1,
          window_seconds = EXCLUDED.window_seconds,
          expires_at = EXCLUDED.expires_at,
          updated_at = v_now
    WHERE rl.request_count < p_max_requests
    RETURNING rl.request_count INTO v_burst_count;

    IF v_burst_count IS NULL THEN
      v_rejected_retry := v_burst_retry;
      RAISE EXCEPTION USING ERRCODE = 'P0001';
    END IF;

    v_remaining := GREATEST(0, p_max_requests - v_burst_count);

    IF p_daily_max_requests IS NOT NULL THEN
      INSERT INTO public.api_rate_limits AS rl (
        user_id, bucket, window_start, window_seconds, expires_at, request_count, updated_at
      )
      VALUES (
        v_uid, v_daily_bucket, v_daily_start, p_daily_window_seconds, v_daily_expires, 1, v_now
      )
      ON CONFLICT (user_id, bucket, window_start) DO UPDATE
        SET request_count = rl.request_count + 1,
            window_seconds = EXCLUDED.window_seconds,
            expires_at = EXCLUDED.expires_at,
            updated_at = v_now
      WHERE rl.request_count < p_daily_max_requests
      RETURNING rl.request_count INTO v_daily_count;

      IF v_daily_count IS NULL THEN
        v_rejected_retry := v_daily_retry;
        RAISE EXCEPTION USING ERRCODE = 'P0001';
      END IF;

      v_remaining := LEAST(v_remaining, GREATEST(0, p_daily_max_requests - v_daily_count));
    END IF;

    RETURN QUERY SELECT TRUE, v_remaining, 0;
  EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
      RETURN QUERY SELECT FALSE, 0, GREATEST(1, v_rejected_retry);
  END;
END;
$$;

REVOKE ALL ON FUNCTION public.consume_rate_limit(TEXT, INTEGER, INTEGER, INTEGER, INTEGER)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consume_rate_limit(TEXT, INTEGER, INTEGER, INTEGER, INTEGER)
  TO authenticated;
