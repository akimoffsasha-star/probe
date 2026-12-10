from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any
from urllib.error import URLError
from urllib.request import Request, urlopen


def validate_dashboard_payload(payload: dict[str, Any]) -> list[str]:
    errors: list[str] = []
    if not isinstance(payload, dict):
        return ["Payload must be a JSON object."]

    required_keys = [
        "reference_date",
        "ministry",
        "department",
        "sar",
        "operatingPorts",
        "channels",
        "allPortsRegistry",
        "portFacilities",
        "sarUnits",
        "sarKpiDetails",
        "vesselBreakdown",
    ]
    for key in required_keys:
        if key not in payload:
            errors.append(f"Missing required key: {key}")

    sar = payload.get("sar") or {}
    if isinstance(sar, dict):
        on_duty = sar.get("unitsOnDuty", 0)
        total_units = sar.get("unitsTotal", 0)
        if not isinstance(on_duty, int) or not isinstance(total_units, int) or total_units <= 0:
            errors.append("SAR units must be positive integers.")
        elif on_duty > total_units:
            errors.append("SAR unitsOnDuty cannot exceed unitsTotal.")
        if sar.get("safety24h", 0) < 0 or sar.get("safetyYtd", 0) < 0:
            errors.append("SAR counters cannot be negative.")

    return errors


def _fetch_table(supabase_url: str, api_key: str, table: str, order_by: str = "sort_order.asc") -> list[dict[str, Any]]:
    url = f"{supabase_url.rstrip('/')}/rest/v1/{table}?select=*&order={order_by}"
    req = Request(
        url,
        headers={
            "apikey": api_key,
            "Authorization": f"Bearer {api_key}",
            "Accept": "application/json",
        },
    )
    with urlopen(req, timeout=15) as resp:
        body = resp.read().decode("utf-8")
        parsed = json.loads(body)
        return parsed if isinstance(parsed, list) else []



def _try_fetch_optional_table(supabase_url: str, api_key: str, table: str, order_by: str = "id.asc") -> list[dict[str, Any]] | None:
    try:
        return _fetch_table(supabase_url, api_key, table, order_by)
    except Exception:
        return None


def _build_vessels_from_portsecurity(supabase_url: str, api_key: str, fallback_summary: dict[str, Any], fallback_breakdown: list[dict[str, Any]]) -> tuple[dict[str, int], list[dict[str, Any]]]:
    """
    Якщо у базі Supabase присутні таблиці контуру PortSecurity (`convention_vessels` або `vessels_annual_stats`)
    та містять записи, формує актуальні показники суден і ISSC; інакше повертає значення з `vessel_breakdown` / fallback.
    """
    conv_rows = _try_fetch_optional_table(supabase_url, api_key, "convention_vessels", "id.asc")
    if conv_rows:
        active_rows = [r for r in conv_rows if r.get("is_active") is not False]
        total_v = len(active_rows)
        # Вважаємо судно сертифікованим за ISSC/охорони, якщо є дата свідоцтва або позитивний висновок без «недійсн»/«анульов»/«простроч»
        issc_cnt = 0
        for r in active_rows:
            cert_exp = str(r.get("cert_expiry") or "").strip()
            excl = str(r.get("conclusion") or "").lower()
            if cert_exp and not any(bad in excl for bad in ("недійсн", "анульов", "призупин", "відмов")):
                issc_cnt += 1
        summary = {"total": total_v, "isscIssued": issc_cnt}
        breakdown = [
            {
                "category": "Конвенційні судна під прапором України (реєстр PortSecurity / SOLAS гл. XI-2)",
                "total": total_v,
                "issc": issc_cnt,
                "flag": "Україна",
                "note": f"Активних записів у convention_vessels: {total_v} (із зазначеним строком свідоцтва/допуску: {issc_cnt})",
            }
        ]
        return summary, breakdown

    annual_rows = _try_fetch_optional_table(supabase_url, api_key, "vessels_annual_stats", "year.desc")
    if annual_rows:
        latest_year = max((int(r["year"]) for r in annual_rows if r.get("year") is not None), default=None)
        if latest_year is not None:
            yr_rows = [r for r in annual_rows if int(r.get("year") or 0) == latest_year]
            if yr_rows:
                # Використовуємо агреговані суми або останні метрики, якщо є
                total_v = fallback_summary.get("total", 0)
                issc_v = fallback_summary.get("isscIssued", 0)
                mapped = []
                for idx, r in enumerate(sorted(yr_rows, key=lambda x: int(x.get("metric_order") or idx + 1)), start=1):
                    val = int(r.get("metric_value") or r.get("total_vessels") or 0)
                    mapped.append({
                        "category": str(r.get("metric_name") or f"Показник {idx}"),
                        "total": val,
                        "issc": val,
                        "flag": "Україна",
                        "note": f"Звітний рік {latest_year} (vessels_annual_stats)",
                    })
                return {"total": total_v, "isscIssued": issc_v}, mapped

    return fallback_summary, fallback_breakdown


def build_payload_from_supabase(supabase_url: str, api_key: str, fallback: dict[str, Any]) -> dict[str, Any]:
    metrics_rows = _fetch_table(supabase_url, api_key, "sar_metrics", "id.asc")
    if not metrics_rows:
        raise RuntimeError("Table sar_metrics returned no rows.")
    m = metrics_rows[0]

    op_ports = [
        {
            "id": r["id"],
            "name": r["name"],
            "locode": r["locode"],
            "statusType": r["status_type"],
            "statusLabel": r["status_label"],
            "format": r["format_work"],
            "berthsActive": r["berths_active"],
            "draftMax": r["draft_max"],
            "note": r["note"],
        }
        for r in _fetch_table(supabase_url, api_key, "operating_ports", "sort_order.asc")
    ]

    ch_rows = [
        {
            "id": r["id"],
            "name": r["name"],
            "shortDesc": r["short_desc"],
            "statusType": r["status_type"],
            "statusLabel": r["status_label"],
            "maxDraft": r["max_draft"],
            "mode": r["mode"],
            "details": r["details"],
        }
        for r in _fetch_table(supabase_url, api_key, "channels_status", "sort_order.asc")
    ]

    ports_reg = [
        {
            "name": r["name"],
            "locode": r["locode"],
            "basin": r["basin"],
            "status": r["status"],
            "statusLabel": r["status_label"],
            "facilities": int(r["facilities_count"]),
            "note": r["note"],
        }
        for r in _fetch_table(supabase_url, api_key, "seaports", "sort_order.asc")
    ]

    fac_rows = [
        {
            "id": r["id"],
            "name": r["name"],
            "port": r["port_name"],
            "status": r["status"],
            "statusLabel": r["status_label"],
            "secLevel": r["security_level"],
            "actCode": r["act_code"],
            "actValid": bool(r["act_valid"]),
            "planStatus": r["plan_status"],
            "planLabel": r["plan_label"],
        }
        for r in _fetch_table(supabase_url, api_key, "port_facilities", "sort_order.asc")
    ]

    units_rows = [
        {
            "unit": r["unit_name"],
            "base": r["base_name"],
            "status": r["status"],
            "readiness": r["readiness"],
        }
        for r in _fetch_table(supabase_url, api_key, "sar_units", "sort_order.asc")
    ]

    kpi_details: dict[str, Any] = {}
    for key, base_block in (fallback.get("sarKpiDetails") or {}).items():
        kpi_details[key] = {"title": base_block.get("title", key), "events": []}
    for r in _fetch_table(supabase_url, api_key, "sar_kpi_events", "sort_order.asc"):
        k = r["kpi_key"]
        if k not in kpi_details:
            kpi_details[k] = {"title": r.get("kpi_title", k), "events": []}
        elif r.get("kpi_title"):
            kpi_details[k]["title"] = r["kpi_title"]
        kpi_details[k]["events"].append(
            {
                "time": r["event_time"],
                "vessel": r["vessel"],
                "channel": r["channel"],
                "action": r["action_text"],
                "status": r["status_label"],
            }
        )

    vessels_rows = [
        {
            "category": r["category"],
            "total": int(r["total_vessels"]),
            "issc": int(r["issc_issued"]),
            "flag": r.get("flag_state", "Україна"),
            "note": r["note"],
        }
        for r in _fetch_table(supabase_url, api_key, "vessel_breakdown", "sort_order.asc")
    ]

    total_v = sum(v["total"] for v in vessels_rows)
    total_issc = sum(v["issc"] for v in vessels_rows)
    vessels_summary, vessels_rows = _build_vessels_from_portsecurity(
        supabase_url,
        api_key,
        {"total": total_v, "isscIssued": total_issc},
        vessels_rows or fallback["vesselBreakdown"],
    )

    return {
        "reference_date": m.get("reference_date") or fallback["reference_date"],
        "ministry": m.get("ministry") or fallback["ministry"],
        "department": m.get("department") or fallback["department"],
        "sar": {
            "distress24h": int(m["distress_24h"]),
            "distressYtd": int(m["distress_ytd"]),
            "ops24h": int(m["ops_24h"]),
            "opsYtd": int(m["ops_ytd"]),
            "rescued24h": int(m["rescued_24h"]),
            "rescuedYtd": int(m["rescued_ytd"]),
            "escort24h": int(m["escort_24h"]),
            "escortYtd": int(m["escort_ytd"]),
            "safety24h": int(m["safety_24h"]),
            "safetyYtd": int(m["safety_ytd"]),
            "unitsOnDuty": int(m["units_on_duty"]),
            "unitsTotal": int(m["units_total"]),
        },
        "vesselsSummary": vessels_summary,
        "operatingPorts": op_ports or fallback["operatingPorts"],
        "channels": ch_rows or fallback["channels"],
        "allPortsRegistry": ports_reg or fallback["allPortsRegistry"],
        "portFacilities": fac_rows or fallback["portFacilities"],
        "sarUnits": units_rows or fallback["sarUnits"],
        "sarKpiDetails": kpi_details,
        "vesselBreakdown": vessels_rows or fallback["vesselBreakdown"],
    }


def sync_data(json_path: Path) -> dict[str, Any]:
    current = json.loads(json_path.read_text(encoding="utf-8"))
    supabase_url = (
        os.environ.get("SUPABASE_URL", "").strip()
        or os.environ.get("NEXT_PUBLIC_SUPABASE_URL", "").strip()
    )
    supabase_key = (
        os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
        or os.environ.get("SUPABASE_ANON_KEY", "").strip()
        or os.environ.get("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "").strip()
    )

    if supabase_url and supabase_key:
        try:
            payload = build_payload_from_supabase(supabase_url, supabase_key, current)
        except (URLError, RuntimeError, KeyError, TypeError, ValueError) as exc:
            raise RuntimeError(f"Supabase sync failed: {exc}") from exc
    else:
        payload = current

    errors = validate_dashboard_payload(payload)
    if errors:
        raise ValueError("Dashboard payload validation failed: " + "; ".join(errors))

    json_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return payload


def _run_edge_case_tests() -> None:
    sample = json.loads(Path("dashboard-data.json").read_text(encoding="utf-8"))
    assert validate_dashboard_payload(sample) == []

    bad_units = json.loads(json.dumps(sample))
    bad_units["sar"]["unitsOnDuty"] = 99
    assert any("unitsOnDuty" in e for e in validate_dashboard_payload(bad_units))

    neg_val = json.loads(json.dumps(sample))
    neg_val["sar"]["safetyYtd"] = -5
    assert any("negative" in e for e in validate_dashboard_payload(neg_val))

    assert len(validate_dashboard_payload("not-a-dict")) == 1  # type: ignore[arg-type]


if __name__ == "__main__":
    base = Path(__file__).resolve().parent / "dashboard-data.json"
    data = sync_data(base)
    _run_edge_case_tests()
    vs = data.get("vesselsSummary") or {}
    print(f"OK: synced & validated {len(data['allPortsRegistry'])} ports, {len(data['portFacilities'])} facilities, vessels={vs.get('total')}/ISSC={vs.get('isscIssued')}.")