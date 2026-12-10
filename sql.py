# ---------------------------------------------------------------------------
# DB connection check - read only. GET /api/health/db
# ---------------------------------------------------------------------------

@app.route(route="health/db", auth_level=func.AuthLevel.FUNCTION, methods=["GET"])
def DbConnectionCheck(req: func.HttpRequest) -> func.HttpResponse:
    try:
        conn = get_sql_connection()
        try:
            cur = conn.cursor()
            cur.execute("SELECT TOP 10 * FROM dbo.AP_AuditTrails")
            columns = [c[0] for c in cur.description]
            rows = [dict(zip(columns, r)) for r in cur.fetchall()]
        finally:
            conn.close()
        return func.HttpResponse(json.dumps(
            {"connected": True, "rows": len(rows), "data": rows},
            indent=2, default=str),
            status_code=200, mimetype="application/json")
    except Exception as e:
        logging.exception("DB connection check failed")
        return func.HttpResponse(json.dumps(
            {"connected": False, "error": str(e)[:500]}, indent=2),
            status_code=500, mimetype="application/json")
