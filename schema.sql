-- =============================================================================
-- MIWT / DMVVT — Оперативний дашборд: налаштування схеми, RLS та заповнення даних
-- Виконується у Supabase SQL Editor одним блоком.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.sar_metrics (
    id INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    reference_date TEXT NOT NULL DEFAULT '09.12.2026',
    ministry TEXT NOT NULL DEFAULT 'Міністерство з відновлення, інфраструктури та транспорту України',
    department TEXT NOT NULL DEFAULT 'Департамент морського та внутрішнього водного транспорту',
    distress_24h INTEGER NOT NULL DEFAULT 0 CHECK (distress_24h >= 0),
    distress_ytd INTEGER NOT NULL DEFAULT 0 CHECK (distress_ytd >= 0),
    ops_24h INTEGER NOT NULL DEFAULT 0 CHECK (ops_24h >= 0),
    ops_ytd INTEGER NOT NULL DEFAULT 0 CHECK (ops_ytd >= 0),
    rescued_24h INTEGER NOT NULL DEFAULT 0 CHECK (rescued_24h >= 0),
    rescued_ytd INTEGER NOT NULL DEFAULT 0 CHECK (rescued_ytd >= 0),
    escort_24h INTEGER NOT NULL DEFAULT 0 CHECK (escort_24h >= 0),
    escort_ytd INTEGER NOT NULL DEFAULT 0 CHECK (escort_ytd >= 0),
    safety_24h INTEGER NOT NULL DEFAULT 0 CHECK (safety_24h >= 0),
    safety_ytd INTEGER NOT NULL DEFAULT 0 CHECK (safety_ytd >= 0),
    units_on_duty INTEGER NOT NULL DEFAULT 0 CHECK (units_on_duty >= 0),
    units_total INTEGER NOT NULL DEFAULT 1 CHECK (units_total > 0 AND units_on_duty <= units_total),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.operating_ports (
    id TEXT PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    name TEXT NOT NULL,
    locode VARCHAR(5) NOT NULL,
    status_type TEXT NOT NULL CHECK (status_type IN ('unrestricted', 'restricted')),
    status_label TEXT NOT NULL,
    format_work TEXT NOT NULL,
    berths_active TEXT NOT NULL,
    draft_max TEXT NOT NULL,
    note TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.channels_status (
    id TEXT PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    name TEXT NOT NULL,
    short_desc TEXT NOT NULL,
    status_type TEXT NOT NULL CHECK (status_type IN ('open', 'restricted', 'closed')),
    status_label TEXT NOT NULL,
    max_draft TEXT NOT NULL,
    mode TEXT NOT NULL,
    details TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.seaports (
    locode VARCHAR(5) PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    name TEXT NOT NULL,
    basin TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('open', 'closed', 'inactive')),
    status_label TEXT NOT NULL,
    facilities_count INTEGER NOT NULL DEFAULT 0 CHECK (facilities_count >= 0),
    note TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.port_facilities (
    id TEXT PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    name TEXT NOT NULL,
    port_name TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('open', 'inactive')),
    status_label TEXT NOT NULL,
    security_level TEXT NOT NULL,
    act_code TEXT NOT NULL,
    act_valid BOOLEAN NOT NULL DEFAULT FALSE,
    plan_status TEXT NOT NULL CHECK (plan_status IN ('active', 'inactive')),
    plan_label TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.sar_units (
    id SERIAL PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    unit_name TEXT NOT NULL,
    base_name TEXT NOT NULL,
    status TEXT NOT NULL,
    readiness TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.sar_kpi_events (
    id SERIAL PRIMARY KEY,
    kpi_key TEXT NOT NULL CHECK (kpi_key IN ('distress', 'operations', 'rescued', 'escort', 'safety')),
    kpi_title TEXT NOT NULL,
    sort_order INTEGER NOT NULL DEFAULT 100,
    event_time TEXT NOT NULL,
    vessel TEXT NOT NULL,
    channel TEXT NOT NULL,
    action_text TEXT NOT NULL,
    status_label TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.vessel_breakdown (
    id SERIAL PRIMARY KEY,
    sort_order INTEGER NOT NULL DEFAULT 100,
    category TEXT NOT NULL,
    total_vessels INTEGER NOT NULL DEFAULT 0 CHECK (total_vessels >= 0),
    issc_issued INTEGER NOT NULL DEFAULT 0 CHECK (issc_issued >= 0 AND issc_issued <= total_vessels),
    flag_state TEXT NOT NULL DEFAULT 'Україна',
    note TEXT NOT NULL
);

-- Безпечне вирівнювання існуючих таблиць (якщо створювались раніше)
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS sort_order INTEGER NOT NULL DEFAULT 100;
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS status_label TEXT NOT NULL DEFAULT 'Активний';
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS note TEXT NOT NULL DEFAULT '';

ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS id TEXT;
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS sort_order INTEGER NOT NULL DEFAULT 100;
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS name TEXT NOT NULL DEFAULT '';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS port_name TEXT NOT NULL DEFAULT '';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'open';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS status_label TEXT NOT NULL DEFAULT 'Відкритий';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS security_level TEXT NOT NULL DEFAULT 'Рівень 1';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS act_code TEXT NOT NULL DEFAULT '';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS act_valid BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS plan_status TEXT NOT NULL DEFAULT 'active';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS plan_label TEXT NOT NULL DEFAULT 'Діючий PFSP';

UPDATE public.port_facilities
SET id = 'LEGACY-' || md5(ctid::text || coalesce(name, '') || coalesce(act_code, ''))
WHERE id IS NULL OR btrim(id) = '';

ALTER TABLE public.port_facilities ALTER COLUMN id SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'port_facilities_id_key'
    ) THEN
        ALTER TABLE public.port_facilities ADD CONSTRAINT port_facilities_id_key UNIQUE (id);
    END IF;
END $$;

-- Row Level Security: публічне читання для дашборду (anon, authenticated)
ALTER TABLE public.sar_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.operating_ports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.channels_status ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seaports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.port_facilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sar_units ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sar_kpi_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vessel_breakdown ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'sar_metrics', 'operating_ports', 'channels_status', 'seaports',
        'port_facilities', 'sar_units', 'sar_kpi_events', 'vessel_breakdown'
    ]
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS "Public read access" ON public.%I;', tbl);
        EXECUTE format('CREATE POLICY "Public read access" ON public.%I FOR SELECT TO anon, authenticated USING (true);', tbl);
    END LOOP;
END $$;
