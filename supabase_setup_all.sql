-- =============================================================================
-- MIWT / DMVVT — Оперативний дашборд: ідемпотентна схема, RLS, індекси та дані
-- Виконується у Supabase SQL Editor одним блоком (безпечний для повторного запуску).
-- =============================================================================

BEGIN;

-- 1. Допоміжна тригерна функція для автоматичного оновлення updated_at
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

-- 2. Основні таблиці оперативного дашборду
CREATE TABLE IF NOT EXISTS public.sar_metrics (
    id INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    reference_date TEXT NOT NULL DEFAULT to_char(NOW() AT TIME ZONE 'Europe/Kyiv', 'DD.MM.YYYY'),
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
    status_type TEXT NOT NULL CHECK (status_type IN ('unrestricted', 'restricted', 'closed')),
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

-- 3. Додаткові таблиці контуру суден PortSecurity (сумісність з sync_script.py та фронтендом)
CREATE TABLE IF NOT EXISTS public.convention_vessels (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    cert_expiry DATE,
    assessment_expiry DATE,
    plan_expiry DATE,
    shipowner_contacts TEXT,
    company_cso TEXT,
    ship_sso TEXT,
    conclusion TEXT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.vessels_annual_stats (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    year INTEGER NOT NULL,
    metric_order INTEGER NOT NULL DEFAULT 100,
    metric_name TEXT NOT NULL,
    metric_value INTEGER NOT NULL DEFAULT 0 CHECK (metric_value >= 0),
    total_vessels INTEGER NOT NULL DEFAULT 0 CHECK (total_vessels >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.vessel_inspections (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vessel_name TEXT NOT NULL,
    cert_issued TEXT,
    flag TEXT DEFAULT 'Україна',
    inspection_date DATE NOT NULL,
    inspection_type TEXT,
    comments TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. М'яке вирівнювання існуючих таблиць без DROP TABLE CASCADE
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS sort_order INTEGER NOT NULL DEFAULT 100;
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS status_label TEXT NOT NULL DEFAULT 'Активний';
ALTER TABLE public.seaports ADD COLUMN IF NOT EXISTS note TEXT NOT NULL DEFAULT '';

ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS sort_order INTEGER NOT NULL DEFAULT 100;
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS port_name TEXT NOT NULL DEFAULT '';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS status_label TEXT NOT NULL DEFAULT 'Відкритий';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS security_level TEXT NOT NULL DEFAULT 'Рівень 1';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS act_code TEXT NOT NULL DEFAULT '';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS act_valid BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS plan_status TEXT NOT NULL DEFAULT 'active';
ALTER TABLE public.port_facilities ADD COLUMN IF NOT EXISTS plan_label TEXT NOT NULL DEFAULT 'Діючий PFSP';

-- Видаляємо можливий дублюючий constraint, якщо залишився зі старого скрипта
ALTER TABLE public.port_facilities DROP CONSTRAINT IF EXISTS port_facilities_id_key;

-- 5. Тригери updated_at та індекси для швидких REST-запитів
DROP TRIGGER IF EXISTS trg_sar_metrics_updated_at ON public.sar_metrics;
CREATE TRIGGER trg_sar_metrics_updated_at
    BEFORE UPDATE ON public.sar_metrics
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_convention_vessels_updated_at ON public.convention_vessels;
CREATE TRIGGER trg_convention_vessels_updated_at
    BEFORE UPDATE ON public.convention_vessels
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE INDEX IF NOT EXISTS idx_operating_ports_sort ON public.operating_ports (sort_order);
CREATE INDEX IF NOT EXISTS idx_channels_status_sort ON public.channels_status (sort_order);
CREATE INDEX IF NOT EXISTS idx_seaports_sort ON public.seaports (sort_order);
CREATE INDEX IF NOT EXISTS idx_port_facilities_sort ON public.port_facilities (sort_order);
CREATE INDEX IF NOT EXISTS idx_port_facilities_port ON public.port_facilities (port_name);
CREATE INDEX IF NOT EXISTS idx_sar_kpi_events_key_sort ON public.sar_kpi_events (kpi_key, sort_order);

-- 6. Заповнення / актуалізація даних (reference_date динамічно = поточна дата Києва)
INSERT INTO public.sar_metrics (
    id, reference_date, ministry, department,
    distress_24h, distress_ytd, ops_24h, ops_ytd,
    rescued_24h, rescued_ytd, escort_24h, escort_ytd,
    safety_24h, safety_ytd, units_on_duty, units_total
)
VALUES (
    1,
    to_char(NOW() AT TIME ZONE 'Europe/Kyiv', 'DD.MM.YYYY'),
    'Міністерство з відновлення, інфраструктури та транспорту України',
    'Департамент морського та внутрішнього водного транспорту',
    0, 25, 0, 254, 0, 5, 0, 0, 4, 7, 4, 7
)
ON CONFLICT (id) DO UPDATE SET
    reference_date = EXCLUDED.reference_date,
    ministry = EXCLUDED.ministry,
    department = EXCLUDED.department,
    distress_24h = EXCLUDED.distress_24h,
    distress_ytd = EXCLUDED.distress_ytd,
    ops_24h = EXCLUDED.ops_24h,
    ops_ytd = EXCLUDED.ops_ytd,
    rescued_24h = EXCLUDED.rescued_24h,
    rescued_ytd = EXCLUDED.rescued_ytd,
    escort_24h = EXCLUDED.escort_24h,
    escort_ytd = EXCLUDED.escort_ytd,
    safety_24h = EXCLUDED.safety_24h,
    safety_ytd = EXCLUDED.safety_ytd,
    units_on_duty = EXCLUDED.units_on_duty,
    units_total = EXCLUDED.units_total;

INSERT INTO public.operating_ports (id, sort_order, name, locode, status_type, status_label, format_work, berths_active, draft_max, note) VALUES
    ('pivdennyi', 1, 'МТП «Південний»', 'UAYUZ', 'restricted', 'Відновлено / інцидент', 'Цілодобово (24/7)', '12 / 14', '18.5 м', '12:00 28.11 відсутнє електропостачання на всіх об’єктах; 14:00 28.11 відновлено на АТ «ОПЗ», ПФ ДП «АМПУ», ТОВ «Дельта Вільмар»; 10:20 29.11 відновлено на всіх об’єктах. Працює без обмежень. 10:56–11:00 29.11.2026 влучання БПЛА в адмінбудівлю ПФ ДП «АМПУ» №605 (не використовується). Пожежу ліквідовано о 12:24 ДСНС. Постраждалих немає.'),
    ('chornomorsk', 2, 'МТП «Чорноморськ»', 'UAILK', 'unrestricted', 'Без обмежень', 'Цілодобово (24/7)', '14 / 16', '14.5 м', 'Без обмежень по енергозабезпеченню'),
    ('odessa', 3, 'МТП «Одеса»', 'UAODS', 'unrestricted', 'Без обмежень', 'Цілодобово (24/7)', '18 / 22', '13.5 м', 'Без обмежень по енергозабезпеченню'),
    ('izmail', 4, 'МТП «Ізмаїл»', 'UAIZM', 'unrestricted', 'Без обмежень', 'Цілодобово (24/7)', '11 / 12', '7.0 м', 'Без обмежень по енергозабезпеченню'),
    ('reni', 5, 'МТП «Рені»', 'UARKI', 'unrestricted', 'Без обмежень', 'Цілодобово (24/7)', '9 / 10', '7.0 м', 'Без обмежень. РП «Орлівка» та паромний комплекс працюють у штатному режимі.'),
    ('ust-dunaisk', 6, 'МТП «Усть-Дунайськ»', 'UAUDN', 'restricted', 'Обмеження живлення', 'Обмеження живлення', '3 / 4', '5.2 м', 'Працює з обмеженнями по енергозабезпеченню: на об’єктах ТОВ «Вімексім Логістік» (м. Вилкове та причальна споруда на 40-му км р. Дунай) відсутнє електроживлення.'),
    ('mykolaiv', 7, 'МТП «Миколаїв»', 'UAMKV', 'unrestricted', 'Без обмежень', 'Штатний режим', '0 / 15', '10.3 м', 'Працює в штатному режимі'),
    ('olvia', 8, 'СМП «Ольвія»', 'UAOLV', 'unrestricted', 'Без обмежень', 'Штатний режим', '0 / 7', '10.5 м', 'Працює в штатному режимі'),
    ('bilhorod-dnistrovskyi', 9, 'МТП «Білгород-Дністровський»', 'UABDG', 'unrestricted', 'Без обмежень', 'Штатний режим', '2 / 5', '5.5 м', 'Працює в штатному режимі')
ON CONFLICT (id) DO UPDATE SET
    sort_order = EXCLUDED.sort_order, name = EXCLUDED.name, locode = EXCLUDED.locode,
    status_type = EXCLUDED.status_type, status_label = EXCLUDED.status_label,
    format_work = EXCLUDED.format_work, berths_active = EXCLUDED.berths_active,
    draft_max = EXCLUDED.draft_max, note = EXCLUDED.note;

INSERT INTO public.channels_status (id, sort_order, name, short_desc, status_type, status_label, max_draft, mode, details) VALUES
    ('sulina', 1, 'Канал Суліна', 'Транзит Дунай — Чорне море', 'closed', 'Закрито', '7.32 м', 'Рух суден закрито через погоду', 'Несприятливі погодні умови з 22:00 27.11.2026'),
    ('bystre', 2, 'МПК гирло «Бистре»', 'Судновий хід р. Дунай — Чорне море', 'open', 'Відкрито', '6.50 м', 'Прохід суден до портів Дунаю відкрито', 'Прохід суден до портів Дунаю відкрито'),
    ('bdlk', 3, 'Бузько-Дніпровсько-Лиманський канал', 'Підхід до портів Миколаїв та Ольвія', 'closed', 'Закрито', '—', 'Обмеження навігації воєнного стану', 'Обмеження навігації воєнного стану'),
    ('kherson-ch', 4, 'Херсонський морський канал', 'Акваторія Дніпро-Бузького лиману', 'closed', 'Закрито', '—', 'Обмеження навігації воєнного стану', 'Обмеження навігації воєнного стану'),
    ('ua-corridor', 5, 'Український морський коридор (Велика Одеса)', 'Одеса · Чорноморськ · Південний', 'open', 'Відкрито', '15.0 м', 'Прохід суден коридором відкрито', 'Прохід суден коридором до портів Великої Одеси відкрито')
ON CONFLICT (id) DO UPDATE SET
    sort_order = EXCLUDED.sort_order, name = EXCLUDED.name, short_desc = EXCLUDED.short_desc,
    status_type = EXCLUDED.status_type, status_label = EXCLUDED.status_label,
    max_draft = EXCLUDED.max_draft, mode = EXCLUDED.mode, details = EXCLUDED.details;

INSERT INTO public.seaports (locode, sort_order, name, basin, status, status_label, facilities_count, note) VALUES
    ('UAODS', 1, 'Одеса', 'Чорне море', 'open', 'Відкритий', 14, 'Працює 24/7 через Український морський коридор'),
    ('UAILK', 2, 'Чорноморськ', 'Чорне море', 'open', 'Відкритий', 11, 'Працює 24/7, задіяні контейнерні та зернові термінали'),
    ('UAYUZ', 3, 'Південний', 'Чорне море', 'open', 'Відкритий', 9, 'Працює з оперативними безпековими обмеженнями'),
    ('UAIZM', 4, 'Ізмаїл', 'Дунай', 'open', 'Відкритий', 7, 'Цілодобова перевалка вантажів Дунайського кластера'),
    ('UAREN', 5, 'Рені', 'Дунай', 'open', 'Відкритий', 5, 'Працює з обмеженнями за світловим часом та рівнем води'),
    ('UAUDY', 6, 'Усть-Дунайськ', 'Дунай', 'open', 'Відкритий', 2, 'Робота за заявками та погодними умовами'),
    ('UANLV', 7, 'Миколаїв', 'Бузький лиман', 'closed', 'Закритий', 6, 'Тимчасово закритий через неможливість виходу через БДЛК'),
    ('UAOLV', 8, 'Ольвія', 'Бузький лиман', 'closed', 'Закритий', 2, 'Спеціалізований порт; рух суден заблоковано'),
    ('UAKHE', 9, 'Херсон', 'Дніпро', 'closed', 'Закритий', 2, 'Закрито через воєнні дії в акваторії р. Дніпро'),
    ('UABGD', 10, 'Білгород-Дністровський', 'Дністровський лиман', 'closed', 'Закритий', 1, 'Закритий для суднозаходів; об''єкт в процесі реорганізації'),
    ('UASKA', 11, 'Скадовськ', 'Джарилгацька зат.', 'closed', 'Закритий', 1, 'Тимчасово окупований, закритий для міжнародного судноплавства'),
    ('UABRD', 12, 'Бердянськ', 'Азовське море', 'closed', 'Закритий', 1, 'Тимчасово окупований, офіційно закритий наказом МІУ'),
    ('UAMPW', 13, 'Маріуполь', 'Азовське море', 'closed', 'Закритий', 3, 'Тимчасово окупований, офіційно закритий наказом МІУ'),
    ('UASVP', 14, 'Севастополь', 'АР Крим', 'inactive', 'Неактивний', 0, 'Виведений з-під контролю; реєстрація ПЗ неактивна'),
    ('UAKER', 15, 'Керч', 'АР Крим', 'inactive', 'Неактивний', 0, 'Виведений з-під контролю; реєстрація ПЗ неактивна'),
    ('UAFEO', 16, 'Феодосія', 'АР Крим', 'inactive', 'Неактивний', 0, 'Виведений з-під контролю; реєстрація ПЗ неактивна'),
    ('UAEVP', 17, 'Євпаторія', 'АР Крим', 'inactive', 'Неактивний', 0, 'Виведений з-під контролю; реєстрація ПЗ неактивна'),
    ('UAYAL', 18, 'Ялта', 'АР Крим', 'inactive', 'Неактивний', 0, 'Виведений з-під контролю; реєстрація ПЗ неактивна')
ON CONFLICT (locode) DO UPDATE SET
    sort_order = EXCLUDED.sort_order, name = EXCLUDED.name, basin = EXCLUDED.basin,
    status = EXCLUDED.status, status_label = EXCLUDED.status_label,
    facilities_count = EXCLUDED.facilities_count, note = EXCLUDED.note;

INSERT INTO public.port_facilities (id, sort_order, name, port_name, status, status_label, security_level, act_code, act_valid, plan_status, plan_label) VALUES
    ('PF-001', 1, 'Термінал генеральних вантажів №1', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202401', TRUE, 'active', 'Діючий PFSP'),
    ('PF-002', 2, 'Рудно-вугільний причальний комплекс №2', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202402', TRUE, 'active', 'Діючий PFSP'),
    ('PF-003', 3, 'Поромно-логістичний термінал №3', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202403', TRUE, 'active', 'Діючий PFSP'),
    ('PF-004', 4, 'Причал нафтопродуктів та бункерування №4', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202404', TRUE, 'active', 'Діючий PFSP'),
    ('PF-005', 5, 'Металургійний вантажний район №5', 'Одеса', 'open', 'Відкритий', 'Рівень 2', 'UA-ODS-202405', TRUE, 'active', 'Діючий PFSP'),
    ('PF-006', 6, 'Зерновий перевантажувальний комплекс №6', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202406', TRUE, 'active', 'Діючий PFSP'),
    ('PF-007', 7, 'Термінал генеральних вантажів №7', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202407', TRUE, 'active', 'Діючий PFSP'),
    ('PF-008', 8, 'Рудно-вугільний причальний комплекс №8', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202408', TRUE, 'active', 'Діючий PFSP'),
    ('PF-009', 9, 'Поромно-логістичний термінал №9', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202409', TRUE, 'active', 'Діючий PFSP'),
    ('PF-010', 10, 'Причал нафтопродуктів та бункерування №10', 'Одеса', 'open', 'Відкритий', 'Рівень 2', 'UA-ODS-202410', TRUE, 'active', 'Діючий PFSP'),
    ('PF-011', 11, 'Металургійний вантажний район №11', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202411', TRUE, 'active', 'Діючий PFSP'),
    ('PF-012', 12, 'Зерновий перевантажувальний комплекс №12', 'Одеса', 'open', 'Відкритий', 'Рівень 1', 'UA-ODS-202412', TRUE, 'active', 'Діючий PFSP'),
    ('PF-013', 13, 'Термінал генеральних вантажів №1', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202413', TRUE, 'active', 'Діючий PFSP'),
    ('PF-014', 14, 'Рудно-вугільний причальний комплекс №2', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202414', TRUE, 'active', 'Діючий PFSP'),
    ('PF-015', 15, 'Поромно-логістичний термінал №3', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 2', 'UA-ILK-202415', TRUE, 'active', 'Діючий PFSP'),
    ('PF-016', 16, 'Причал нафтопродуктів та бункерування №4', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202416', TRUE, 'active', 'Діючий PFSP'),
    ('PF-017', 17, 'Металургійний вантажний район №5', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202417', TRUE, 'active', 'Діючий PFSP'),
    ('PF-018', 18, 'Зерновий перевантажувальний комплекс №6', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202418', TRUE, 'active', 'Діючий PFSP'),
    ('PF-019', 19, 'Термінал генеральних вантажів №7', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202419', TRUE, 'active', 'Діючий PFSP'),
    ('PF-020', 20, 'Рудно-вугільний причальний комплекс №8', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 2', 'UA-ILK-202420', TRUE, 'active', 'Діючий PFSP'),
    ('PF-021', 21, 'Поромно-логістичний термінал №9', 'Чорноморськ', 'open', 'Відкритий', 'Рівень 1', 'UA-ILK-202421', TRUE, 'active', 'Діючий PFSP'),
    ('PF-022', 22, 'Пасажирсько-службовий пірс №1', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202422', TRUE, 'active', 'Діючий PFSP'),
    ('PF-023', 23, 'Контейнерний термінал №2', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202423', TRUE, 'active', 'Діючий PFSP'),
    ('PF-024', 24, 'Наливний та олійний термінал №3', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202424', TRUE, 'active', 'Діючий PFSP'),
    ('PF-025', 25, 'Хіміко-індустріальний причал №4', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202425', TRUE, 'active', 'Діючий PFSP'),
    ('PF-026', 26, 'Універсальний стивідорний термінал №5', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202426', TRUE, 'active', 'Діючий PFSP'),
    ('PF-027', 27, 'Агропромисловий експортний термінал №6', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202427', TRUE, 'active', 'Діючий PFSP'),
    ('PF-028', 28, 'Пасажирсько-службовий пірс №7', 'Південний', 'open', 'Відкритий', 'Рівень 2', 'UA-YUZ-202428', TRUE, 'active', 'Діючий PFSP'),
    ('PF-029', 29, 'Поромно-логістичний термінал №1', 'Ізмаїл', 'open', 'Відкритий', 'Рівень 1', 'UA-IZM-202429', TRUE, 'active', 'Діючий PFSP'),
    ('PF-030', 30, 'Причал нафтопродуктів та бункерування №2', 'Ізмаїл', 'open', 'Відкритий', 'Рівень 2', 'UA-IZM-202430', TRUE, 'active', 'Діючий PFSP'),
    ('PF-031', 31, 'Металургійний вантажний район №3', 'Ізмаїл', 'open', 'Відкритий', 'Рівень 1', 'UA-IZM-202431', TRUE, 'active', 'Діючий PFSP'),
    ('PF-032', 32, 'Зерновий перевантажувальний комплекс №4', 'Ізмаїл', 'open', 'Відкритий', 'Рівень 1', 'UA-IZM-202432', TRUE, 'active', 'Діючий PFSP'),
    ('PF-033', 33, 'Термінал генеральних вантажів №5', 'Ізмаїл', 'open', 'Відкритий', 'Рівень 1', 'UA-IZM-202433', TRUE, 'active', 'Діючий PFSP'),
    ('PF-034', 34, 'Пасажирсько-службовий пірс №1', 'Рені', 'open', 'Відкритий', 'Рівень 1', 'UA-REN-202434', TRUE, 'active', 'Діючий PFSP'),
    ('PF-035', 35, 'Контейнерний термінал №2', 'Рені', 'open', 'Відкритий', 'Рівень 2', 'UA-REN-202435', TRUE, 'active', 'Діючий PFSP'),
    ('PF-036', 36, 'Наливний та олійний термінал №3', 'Рені', 'open', 'Відкритий', 'Рівень 1', 'UA-REN-202436', TRUE, 'active', 'Діючий PFSP'),
    ('PF-037', 37, 'Хіміко-індустріальний причал №4', 'Рені', 'open', 'Відкритий', 'Рівень 1', 'UA-REN-202437', TRUE, 'active', 'Діючий PFSP'),
    ('PF-038', 38, 'Наливний та олійний термінал №1', 'Усть-Дунайськ', 'open', 'Відкритий', 'Рівень 1', 'UA-UDY-202438', TRUE, 'active', 'Діючий PFSP'),
    ('PF-039', 39, 'Портовий засіб ODS-1 (Консервація причалу / ремонт)', 'Одеса', 'inactive', 'Неактивний', 'Призупинено', 'UA-ODS-202439', TRUE, 'inactive', 'Недіючий PFSP'),
    ('PF-040', 40, 'Портовий засіб ODS-2 (Консервація причалу / ремонт)', 'Одеса', 'inactive', 'Неактивний', 'Призупинено', 'UA-ODS-202440', TRUE, 'inactive', 'Недіючий PFSP'),
    ('PF-041', 41, 'Портовий засіб ILK-1 (Технічне переоснащення)', 'Чорноморськ', 'inactive', 'Неактивний', 'Призупинено', 'UA-ILK-202441', TRUE, 'inactive', 'Недіючий PFSP'),
    ('PF-042', 42, 'Портовий засіб ILK-2 (Технічне переоснащення)', 'Чорноморськ', 'inactive', 'Неактивний', 'Призупинено', 'UA-ILK-202442', TRUE, 'inactive', 'Недіючий PFSP'),
    ('PF-043', 43, 'Портовий засіб NLV-1 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-044', 44, 'Портовий засіб NLV-2 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-045', 45, 'Портовий засіб NLV-3 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-046', 46, 'Портовий засіб NLV-4 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-047', 47, 'Портовий засіб NLV-5 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-048', 48, 'Портовий засіб NLV-6 (Порт тимчасово закритий)', 'Миколаїв', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-049', 49, 'Портовий засіб OLV-1 (Порт тимчасово закритий)', 'Ольвія', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-050', 50, 'Портовий засіб OLV-2 (Порт тимчасово закритий)', 'Ольвія', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-051', 51, 'Портовий засіб KHE-1 (Зона бойових дій)', 'Херсон', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-052', 52, 'Портовий засіб KHE-2 (Зона бойових дій)', 'Херсон', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-053', 53, 'Портовий засіб MPW-1 (Тимчасова окупація)', 'Маріуполь', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-054', 54, 'Портовий засіб MPW-2 (Тимчасова окупація)', 'Маріуполь', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-055', 55, 'Портовий засіб MPW-3 (Тимчасова окупація)', 'Маріуполь', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-056', 56, 'Портовий засіб BRD-1 (Тимчасова окупація)', 'Бердянськ', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-057', 57, 'Портовий засіб SKA-1 (Тимчасова окупація)', 'Скадовськ', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-058', 58, 'Портовий засіб BGD-1 (Суднозаходи призупинено)', 'Білгород-Дністровський', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-059', 59, 'Портовий засіб REN-1 (План на перегляді)', 'Рені', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-060', 60, 'Портовий засіб UDY-1 (Резервний термінал)', 'Усть-Дунайськ', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-061', 61, 'Портовий засіб YUZ-1 (Реконструкція гідротехніки)', 'Південний', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-062', 62, 'Портовий засіб YUZ-2 (Реконструкція гідротехніки)', 'Південний', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-063', 63, 'Портовий засіб IZM-1 (Оновлення оцінки охорони)', 'Ізмаїл', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP'),
    ('PF-064', 64, 'Портовий засіб IZM-2 (Оновлення оцінки охорони)', 'Ізмаїл', 'inactive', 'Неактивний', 'Призупинено', 'Термін дії призуп.', FALSE, 'inactive', 'Недіючий PFSP')
ON CONFLICT (id) DO UPDATE SET
    sort_order = EXCLUDED.sort_order, name = EXCLUDED.name, port_name = EXCLUDED.port_name,
    status = EXCLUDED.status, status_label = EXCLUDED.status_label,
    security_level = EXCLUDED.security_level, act_code = EXCLUDED.act_code,
    act_valid = EXCLUDED.act_valid, plan_status = EXCLUDED.plan_status,
    plan_label = EXCLUDED.plan_label;

TRUNCATE TABLE public.sar_units, public.sar_kpi_events, public.vessel_breakdown RESTART IDENTITY;

INSERT INTO public.sar_units (sort_order, unit_name, base_name, status, readiness) VALUES
    (1, 'РК «Сапфір»', 'Одеса', 'На чергуванні', '15 хв'),
    (2, 'РК «Олександр Охрименко»', 'Південний', 'На чергуванні', '15 хв'),
    (3, 'ПРК-01 «Чорноморець»', 'Чорноморськ', 'На чергуванні', '10 хв'),
    (4, 'ПРК-03 «Дунай»', 'Ізмаїл', 'На чергуванні', '10 хв'),
    (5, 'ПРК-05 «Рені»', 'Рені', 'На чергуванні', '15 хв'),
    (6, 'ПРК-07 «Шквал»', 'Усть-Дунайськ', 'На чергуванні', '20 хв'),
    (7, 'ШРЧ-12 (швидкісний катер)', 'Одеса', 'На чергуванні', '5 хв'),
    (8, 'ШРЧ-14 (швидкісний катер)', 'Чорноморськ', 'На чергуванні', '5 хв'),
    (9, 'ШРЧ-16 (швидкісний катер)', 'Ізмаїл', 'На чергуванні', '5 хв'),
    (10, 'МРКЦ Одеса (берегова група)', 'Одеса', 'На чергуванні', 'Постійна'),
    (11, 'МРКП Ізмаїл (берегова група)', 'Ізмаїл', 'На чергуванні', 'Постійна'),
    (12, 'ГРП-02 (водолазно-рятувальна)', 'Одеса', 'На чергуванні', '20 хв'),
    (13, 'Авіаційна група (вертоліт Мі-8)', 'Одеса-Схід', 'На чергуванні', '30 хв'),
    (14, 'ПРК-09 «Бриз»', 'Південний', 'На чергуванні', '15 хв'),
    (15, 'ПРК-02 «Аметист»', 'Одеса', 'Технічний резерв', 'Регламент'),
    (16, 'ШРЧ-11', 'Чорноморськ', 'Технічний резерв', 'ТО-2'),
    (17, 'ПРК-04 «Лиман»', 'Резервна база', 'Передислокація', 'Резерв'),
    (18, 'БРЗ «Азов»', 'Резервна база', 'Консервація', 'Не активний');

INSERT INTO public.sar_kpi_events (kpi_key, kpi_title, sort_order, event_time, vessel, channel, action_text, status_label) VALUES
    ('distress', 'Сигнали лиха (отримано та опрацьовано)', 1, '09.12 04:18', 'm/v Kestrel (IMO 9412803)', 'GMDSS DSC Ch.70 / VHF 16', 'Підтверджено, встановлено зв''язок, залучено РК', 'Опрацьовано'),
    ('distress', 'Сигнали лиха (отримано та опрацьовано)', 2, '08.12 21:40', 'Маломірне судно «Альбатрос»', 'VHF 16 / ЦУР Одеса', 'Втрата ходу в прибережній зоні, надано буксирування', 'Завершено'),
    ('distress', 'Сигнали лиха (отримано та опрацьовано)', 3, '08.12 15:05', 'EPIRB 406 МГц (тестова/хибна)', 'Cospas-Sarsat LUT', 'Верифіковано через судновласника, хибне спрацювання', 'Закрито'),
    ('operations', 'Пошуково-рятувальні операції', 1, '09.12 04:25', 'Операція SAR-2026-094', 'Район підходу до п. Чорноморськ', 'Вихід ПРК-01, стабілізація аварійного буксира', 'Успішно'),
    ('operations', 'Пошуково-рятувальні операції', 2, '08.12 21:48', 'Операція SAR-2026-093', 'Сулинський підхід, миля 4', 'Евакуація 3 членів екіпажу на борт ПРК-03', 'Успішно'),
    ('rescued', 'Врятовано / надано допомогу особам', 1, '09.12 05:10', 'Екіпаж аварійного судна (4 особи)', 'Мед. евакуація / огляд', 'Доставлено на причал, стан задовільний', 'Врятовано: 4'),
    ('rescued', 'Врятовано / надано допомогу особам', 2, '08.12 22:30', 'Екіпаж «Альбатрос» (3 особи)', 'Порт Ізмаїл', 'Обігрів та первинна медична допомога', 'Врятовано: 3'),
    ('escort', 'Супровід суден рятувальними засобами', 1, '09.12 07:15', 'm/v Nordica Grain (DWT 62,000)', 'Підхідний канал п. Південний', 'Супровід ПРК-09 під час проходження в штормових умовах', 'Завершено'),
    ('escort', 'Супровід суден рятувальними засобами', 2, '09.12 02:30', 'm/v Maris Star', 'МПК гирло «Бистре»', 'Чергування ПРК-03 на точці зустрічі', 'Завершено'),
    ('escort', 'Супровід суден рятувальними засобами', 3, '08.12 19:10', 'Конвой №142 (2 судна)', 'Зовнішній рейд Одеса', 'Прикриття РК «Сапфір» на період швартовних операцій', 'Завершено'),
    ('safety', 'Повідомлення категорії «Безпека» (Safety)', 1, '09.12 08:00', 'Берегові радіостанції НАВТЕКС', '518 кГц / VHF', 'Передано 11 навігаційних попереджень (ПРИП / NAVAREA III)', 'Опрацьовано'),
    ('safety', 'Повідомлення категорії «Безпека» (Safety)', 2, '09.12 01:15', 'Запити суден у коридорі (8 суден)', 'VHF Ch.16 / 14', 'Підтверджено гідрометео- та безпекову обстановку', 'Опрацьовано');

INSERT INTO public.vessel_breakdown (sort_order, category, total_vessels, issc_issued, flag_state, note) VALUES
    (1, 'Суховантажні та балкерні судна', 42, 41, 'Україна', 'Зернові та генеральні перевезення'),
    (2, 'Танкери та газовози', 14, 14, 'Україна', '100% чинні свідоцтва ISSC'),
    (3, 'Судна забезпечення, буксири та технічний флот (>500 GT)', 36, 33, 'Україна', '3 судна на плановому доковому ремонті'),
    (4, 'Контейнеровози та судна Ro-Ro / пасажирські', 9, 9, 'Україна', '100% відповідність Главі XI-2 SOLAS'),
    (5, 'Науково-дослідні та рятувальні судна', 13, 11, 'Україна', '2 судна у процедурі подовження ISSC');

-- 7. Єдина конфігурація RLS і прав доступу для ВСІХ таблиць (включно з PortSecurity)
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'sar_metrics',
        'operating_ports',
        'channels_status',
        'seaports',
        'port_facilities',
        'sar_units',
        'sar_kpi_events',
        'vessel_breakdown',
        'convention_vessels',
        'vessels_annual_stats',
        'vessel_inspections'
    ]
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
        EXECUTE format('DROP POLICY IF EXISTS "Public read access" ON public.%I;', tbl);
        EXECUTE format('DROP POLICY IF EXISTS "Public read convention_vessels" ON public.%I;', tbl);
        EXECUTE format('DROP POLICY IF EXISTS "Public read vessel_inspections" ON public.%I;', tbl);
        EXECUTE format('CREATE POLICY "Public read access" ON public.%I FOR SELECT TO anon, authenticated USING (true);', tbl);
    END LOOP;
END $$;

GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;