export default {
  async fetch(request, env) {
    try {
    const u = new URL(request.url);

    // Health check
    if (request.method === "GET" && (u.pathname === "/" || u.pathname === "/health")) {
      return Response.json({
        service: "SARAY LAN attendance receiver",
        status: "online",
        version: "2.1-roster"
      });
    }

    // Only allow authenticated POSTs to the two data endpoints.
    if (request.method !== "POST" || !["/api/punches", "/api/device-users"].includes(u.pathname)) {
      return new Response("Not found", { status: 404 });
    }

    const bridgeToken = env.AYMAN_TOKEN || env.BRIDGE_TOKEN;
    if (!bridgeToken || request.headers.get("X-SARAY-BRIDGE-KEY") !== bridgeToken) {
      return new Response("Unauthorized", { status: 401 });
    }

    if (!env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY) {
      return new Response("Missing Supabase settings", { status: 500 });
    }

    let p;
    try { p = await request.json(); }
    catch { return new Response("Invalid JSON", { status: 400 }); }

    const base = env.SUPABASE_URL.replace(/\/$/, "");

    // Device roster sync: additive/upsert only. Never deletes absent users or touches punch logs.
    if (u.pathname === "/api/device-users") {
      if (!Array.isArray(p.users)) return new Response("users must be an array", { status: 400 });
      if (p.users.length > 300) return new Response("Batch limit exceeded", { status: 413 });
      if (p.users.length === 0) return Response.json({ ok: true, received: 0, synced: 0 });

      const rows = [];
      for (const x of p.users) {
        const employeeNumber = String(x.employee_number ?? "").trim();
        const fullName = String(x.full_name ?? "").trim();
        if (!employeeNumber || !fullName) {
          return new Response("Each user requires employee_number and full_name", { status: 400 });
        }
        rows.push({
          employee_number: employeeNumber,
          full_name: fullName,
          employment_status: x.enabled === false ? "inactive" : "active"
        });
      }

      // Requires a UNIQUE constraint on employees.employee_number.
      const target = base + "/rest/v1/employees?on_conflict=employee_number";
      try {
        const r = await fetch(target, {
          method: "POST",
          headers: {
            apikey: env.SUPABASE_SECRET_KEY,
            Authorization: "Bearer " + env.SUPABASE_SECRET_KEY,
            "Content-Type": "application/json",
            Prefer: "resolution=merge-duplicates,return=representation"
          },
          body: JSON.stringify(rows)
        });
        const responseText = await r.text();
        if (!r.ok) return Response.json({
          ok: false, stage: "supabase_roster_upsert", status: r.status, error: responseText
        }, { status: 502 });
        let saved = [];
        try { saved = responseText ? JSON.parse(responseText) : []; } catch {}
        return Response.json({
          ok: true, received: rows.length, synced: Array.isArray(saved) ? saved.length : 0,
          message: "Device roster upsert complete; no employees or attendance were deleted."
        });
      } catch (err) {
        return Response.json({ ok: false, stage: "network", error: String(err) }, { status: 502 });
      }
    }

    // Existing attendance receiver logic preserved.
    if (!Array.isArray(p.records)) return new Response("records must be an array", { status: 400 });
    if (p.records.length > 500) return new Response("Batch limit exceeded", { status: 413 });
    if (p.records.length === 0) return Response.json({ ok: true, received: 0, inserted: 0, duplicates: 0 });

    const deviceSerial = String(p.device_serial || "UNKNOWN");
    const rows = [];
    for (const x of p.records) {
      if (x.employee_number === undefined || x.employee_number === null ||
          String(x.employee_number).trim() === "" || !x.punch_time ||
          Number.isNaN(Date.parse(x.punch_time))) {
        return new Response("Invalid punch record", { status: 400 });
      }
      rows.push({
        device_serial: deviceSerial,
        employee_number: String(x.employee_number).trim(),
        punch_time: x.punch_time,
        punch_state: x.punch_state == null ? null : String(x.punch_state),
        verify_type: x.verify_type == null ? null : String(x.verify_type),
        raw_payload: typeof x.raw_payload === "string" ? x.raw_payload : JSON.stringify(x.raw_payload ?? {})
      });
    }

    const supabaseUrl = base + "/rest/v1/biometric_logs?on_conflict=device_serial,employee_number,punch_time,punch_state";
    try {
      const r = await fetch(supabaseUrl, {
        method: "POST",
        headers: {
          apikey: env.SUPABASE_SECRET_KEY,
          Authorization: "Bearer " + env.SUPABASE_SECRET_KEY,
          "Content-Type": "application/json",
          Prefer: "resolution=ignore-duplicates,return=representation"
        },
        body: JSON.stringify(rows)
      });
      const responseText = await r.text();
      if (!r.ok) return Response.json({ ok: false, stage: "supabase_insert", status: r.status, error: responseText }, { status: 502 });
      let insertedRows = [];
      try { insertedRows = responseText ? JSON.parse(responseText) : []; } catch {}
      const inserted = Array.isArray(insertedRows) ? insertedRows.length : 0;
      return Response.json({ ok: true, received: rows.length, inserted, duplicates: rows.length - inserted, message: "Batch processed" });
    } catch (err) {
      return Response.json({ ok: false, stage: "network", error: String(err) }, { status: 502 });
    }
    } catch (err) {
      console.error("SARAY attendance Worker uncaught exception:", err?.stack || String(err));
      return Response.json({
        ok: false,
        stage: "worker_uncaught_exception",
        error: String(err?.message || err || "Unknown Worker error")
      }, { status: 500 });
    }
  }
};
