from __future__ import annotations

import json
import os
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

try:
    from zoneinfo import ZoneInfo

    KYIV_TZ = ZoneInfo("Europe/Kyiv")
except Exception:
    KYIV_TZ = timezone.utc


def _current_kyiv_date() -> str:
    return datetime.now(KYIV_TZ).strftime("%d.%m.%Y")


def _current_kyiv_timestamp() -> str:
    return datetime.now(KYIV_TZ).strftime("%d.%m.%Y %H:%M:%S")


def _dedupe_by(items: list[dict[str, Any]], key_fn: Callable[[dict[str, Any]], str]) -> list[dict[str, Any]]:
    seen: set[str] = set()
    out: list[dict[str, Any]] = []
    for item in items:
        key = key_fn(item).strip().lower()
        if not key or key in seen:
            continue
        seen.add(key)
        out.append(item)
    return out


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

    sar = payload.get("sar")
    if not isinstance(sar, dict):
        errors.append("Field 'sar' must be an object.")
    else:
        on_duty = sar.get("unitsOnDuty", 0)
        total_units = sar.get("unitsTotal", 0)
        if not isinstance(on_duty, int) or not isinstance(total_units, int) or total_units <= 0:
            errors.append("SAR units must be positive integers.")
        elif on_duty < 0 or on_duty > total_units:
            errors.append("SAR unitsOnDuty must be between 0 and unitsTotal.")
        if sar.get("safety24h", 0) < 0 or sar.get("safetyYtd", 0) < 0:
            errors.append("SAR counters cannot be negative.")

    vs = payload.get("vesselsSummary")
    if vs is not None:
        if not isinstance(vs, dict):
            errors.append("vesselsSummary must be an object.")
        else:
            total_v = vs.get("total", 0)
            issc_v = vs.get("isscIssued", 0)
            if not isinstance(total_v, int) or not isinstance(issc_v, int) or total_v < 0 or issc_v < 0:
                errors.append("vesselsSummary counts must be non-negative integers.")
            elif total_v > 0 and issc_v > total_v:
                errors.append("vesselsSummary.isscIssued cannot exceed vesselsSummary.total.")

    for list_key in ("operatingPorts", "channels", "allPortsRegistry", "portFacilities", "sarUnits", "vesselBreakdown"):
        if list_key in payload and not isinstance(payload[list_key], list):
            errors.append(f"Field '{list_key}' must be a list.")

    return errors


def _fetch_table(supabase_url: str, api_key: str, table: str, order_by: str = "sort_order.asc") -> list[dict[str, Any]]:
    url = f"{supabase_url.rstrip('/')}/rest/v1/{quote(table)}?select=*&order={quote(order_by)}"
    headers = {
        "apikey": api_key,
        "Accept": "application/json",
    }
    if api_key.count(".") == 2:
        headers["Authorization"] = f"Bearer {api_key}"

    req = Request(url, headers=headers)
    try:
        with urlopen(req, timeout=15) as resp:
            parsed = json.loads(resp.read().decode("utf-8"))
            return parsed if isinstance(parsed, list) else []
    except HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"HTTP {exc.code} fetching {table}: {detail}") from exc


def _try_fetch_optional_table(supabase_url: str, api_key: str, table: str, order_by: str = "id.asc") -> list[dict[str, Any]] | None:
    try:
        return _fetch_table(supabase_url, api_key, table, order_by)
    except Exception:
        return None


def _build_vessels_summary_and_breakdown(
    supabase_url: str,
    api_key: str,
    breakdown_rows: list[dict[str, Any]],
    fallback_summary: dict[str, Any],
    fallback_breakdown: list[dict[str, Any]],
) -> tuple[dict[str, int], list[dict[str, Any]]]:
    """
    Пріоритет:
    1. Поіменний реєстр `convention_vessels` (якщо містить активні судна).
    2. Розбивка по категоріях `vessel_breakdown` (дедуплікована).
    3. Локальний fallback.
    """
    conv_rows = _try_fetch_optional_table(supabase_url, api_key, "convention_vessels", "id.asc")
    if conv_rows:
        active_rows = _dedupe_by(
            [r for r in conv_rows if r.get("is_active") is not False],
            lambda r: str(r.get("name") or r.get("id") or ""),
        )
        if active_rows:
            total_v = len(active_rows)
            bad_tokens = ("недійсн", "анульов", "призупин", "відмов")
            issc_cnt = sum(
                1
                for r in active_rows
                if str(r.get("cert_expiry") or "").strip()
                and not any(bad in str(r.get("conclusion") or "").lower() for bad in bad_tokens)
            )
            return (
                {"total": total_v, "isscIssued": issc_cnt},
                [
                    {
                        "category": "Конвенційні судна під прапором України (реєстр PortSecurity / SOLAS гл. XI-2)",
                        "total": total_v,
                        "issc": issc_cnt,
                        "flag": "Україна",
                        "note": f"Активних записів у convention_vessels: {total_v} (із чинним свідоцтвом: {issc_cnt})",
                    }
                ],
            )

    clean_rows = _dedupe_by(
        breakdown_rows,
        lambda r: f"{r.get('category', '')}|{r.get('flag', '')}",
    )
    if clean_rows:
        total_v = sum(int(v["total"]) for v in clean_rows)
        total_issc = sum(int(v["issc"]) for v in clean_rows)
        if total_v > 0:
            return {"total": total_v, "isscIssued": total_issc}, clean_rows

    clean_fallback = [
        r for r in fallback_breakdown
        if "vessels_annual_stats" not in str(r.get("note") or "")
    ]
    return (
        {
            "total": int(fallback_summary.get("total", 0)),
            "isscIssued": int(fallback_summary.get("isscIssued", 0)),
        },
        _dedupe_by(clean_fallback, lambda r: f"{r.get('category', '')}|{r.get('flag', '')}"),
    )


def build_payload_from_supabase(supabase_url: str, api_key: str, fallback: dict[str, Any]) -> dict[str, Any]:
    metrics_rows = _fetch_table(supabase_url, api_key, "sar_metrics", "id.asc")
    if not metrics_rows:
        raise RuntimeError("Table sar_metrics returned no rows.")
    m = metrics_rows[0]

    op_ports = _dedupe_by(
        [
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
        ],
        lambda p: str(p.get("id") or p.get("locode") or p.get("name") or ""),
    )

    ch_rows = _dedupe_by(
        [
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
        ],
        lambda c: str(c.get("id") or c.get("name") or ""),
    )

    ports_reg = _dedupe_by(
        [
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
        ],
        lambda p: str(p.get("locode") or p.get("name") or ""),
    )

    fac_rows = _dedupe_by(
        [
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
        ],
        lambda f: str(f.get("id") or f"{f.get('port', '')}|{f.get('name', '')}"),
    )

    units_rows = _dedupe_by(
        [
            {
                "unit": r["unit_name"],
                "base": r["base_name"],
                "status": r["status"],
                "readiness": r["readiness"],
            }
            for r in _fetch_table(supabase_url, api_key, "sar_units", "sort_order.asc")
        ],
        lambda u: f"{u.get('unit', '')}|{u.get('base', '')}",
    )

    kpi_details: dict[str, Any] = {
        key: {"title": base_block.get("title", key), "events": []}
        for key, base_block in (fallback.get("sarKpiDetails") or {}).items()
    }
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
    for k, block in kpi_details.items():
        block["events"] = _dedupe_by(
            block["events"],
            lambda ev: f"{ev.get('time', '')}|{ev.get('vessel', '')}|{ev.get('action', '')}",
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

    vessels_summary, final_vessels_rows = _build_vessels_summary_and_breakdown(
        supabase_url,
        api_key,
        vessels_rows,
        fallback.get("vesselsSummary") or {},
        fallback.get("vesselBreakdown") or [],
    )

    return {
        "reference_date": m.get("reference_date") or _current_kyiv_date(),
        "synced_at": _current_kyiv_timestamp(),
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
        "vesselBreakdown": final_vessels_rows,
    }


def sync_data(json_path: Path) -> tuple[dict[str, Any], str]:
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
            source_mode = "supabase"
        except (URLError, RuntimeError, KeyError, TypeError, ValueError) as exc:
            raise RuntimeError(f"Supabase sync failed: {exc}") from exc
    else:
        payload = current
        source_mode = "local-fallback"

    errors = validate_dashboard_payload(payload)
    if errors:
        raise ValueError("Dashboard payload validation failed: " + "; ".join(errors))

    json_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return payload, source_mode


def _run_edge_case_tests(json_path: Path) -> None:
    sample = json.loads(json_path.read_text(encoding="utf-8"))
    assert validate_dashboard_payload(sample) == []

    bad_units = json.loads(json.dumps(sample))
    bad_units["sar"]["unitsOnDuty"] = 999
    assert any("unitsOnDuty" in e for e in validate_dashboard_payload(bad_units))

    neg_val = json.loads(json.dumps(sample))
    neg_val["sar"]["safetyYtd"] = -5
    assert any("negative" in e for e in validate_dashboard_payload(neg_val))

    bad_issc = json.loads(json.dumps(sample))
    bad_issc["vesselsSummary"] = {"total": 10, "isscIssued": 15}
    assert any("isscIssued" in e for e in validate_dashboard_payload(bad_issc))

    assert len(validate_dashboard_payload("not-a-dict")) == 1  # type: ignore[arg-type]


if __name__ == "__main__":
    base = Path(__file__).resolve().parent / "dashboard-data.json"
    data, mode = sync_data(base)
    _run_edge_case_tests(base)
    vs = data.get("vesselsSummary") or {}
    print(
        f"OK ({mode}): synced & validated {len(data['allPortsRegistry'])} ports, "
        f"{len(data['portFacilities'])} facilities, vessels={vs.get('total')}/ISSC={vs.get('isscIssued')}."
    )