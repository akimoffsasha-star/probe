-- PortSecurity Maritime Hub: PostgreSQL / Supabase Compatible Schema
CREATE TABLE IF NOT EXISTS enterprises (
  id SERIAL PRIMARY KEY,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  short_name TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'port_authority',
  access_passcode_hash TEXT,
  description TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS operational_reports (
  id SERIAL PRIMARY KEY,
  enterprise_id INTEGER NOT NULL REFERENCES enterprises(id) ON DELETE CASCADE,
  report_type TEXT NOT NULL,
  report_date TEXT NOT NULL,
  report_time TEXT NOT NULL,
  period_start TEXT,
  period_end TEXT,
  title TEXT NOT NULL,
  dispatcher_name TEXT,
  source_filename TEXT,
  status TEXT NOT NULL DEFAULT 'approved',
  units_on_duty INTEGER,
  units_total INTEGER,
  summary_notes TEXT,
  raw_payload JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS mprs_indicators (
  id SERIAL PRIMARY KEY,
  report_id INTEGER NOT NULL REFERENCES operational_reports(id) ON DELETE CASCADE,
  indicator_order INTEGER NOT NULL,
  indicator_code TEXT NOT NULL,
  indicator_name TEXT NOT NULL,
  daily_count INTEGER NOT NULL DEFAULT 0,
  ytd_count INTEGER NOT NULL DEFAULT 0,
  has_appendix BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS port_statuses (
  id SERIAL PRIMARY KEY,
  report_id INTEGER NOT NULL REFERENCES operational_reports(id) ON DELETE CASCADE,
  port_name TEXT NOT NULL,
  power_status TEXT NOT NULL DEFAULT 'normal',
  power_details TEXT,
  incidents_summary TEXT,
  has_incident BOOLEAN NOT NULL DEFAULT FALSE,
  operational_mode TEXT NOT NULL DEFAULT 'Штатний режим'
);

CREATE TABLE IF NOT EXISTS canal_statuses (
  id SERIAL PRIMARY KEY,
  report_id INTEGER NOT NULL REFERENCES operational_reports(id) ON DELETE CASCADE,
  canal_name TEXT NOT NULL,
  is_open BOOLEAN NOT NULL,
  status_text TEXT NOT NULL,
  reason TEXT
);

CREATE TABLE IF NOT EXISTS security_incidents (
  id SERIAL PRIMARY KEY,
  report_id INTEGER NOT NULL REFERENCES operational_reports(id) ON DELETE CASCADE,
  enterprise_id INTEGER NOT NULL REFERENCES enterprises(id) ON DELETE CASCADE,
  port_or_area TEXT NOT NULL,
  incident_time TEXT,
  category TEXT NOT NULL,
  severity TEXT NOT NULL DEFAULT 'medium',
  description TEXT NOT NULL,
  resolution TEXT,
  casualties INTEGER NOT NULL DEFAULT 0
);
