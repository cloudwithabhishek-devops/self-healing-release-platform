package com.shrp;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.*;
import java.io.IOException;

/** ALB health check. 200 = healthy, 503 = bad release (triggers rollback). */
@WebServlet("/health")
public class HealthServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        resp.setContentType("application/json");
        if (AppInfo.healthy()) {
            resp.setStatus(200);
            resp.getWriter().write("{\"status\":\"UP\",\"version\":\"" + AppInfo.version() + "\"}");
        } else {
            resp.setStatus(503);
            resp.getWriter().write("{\"status\":\"DOWN\",\"version\":\"" + AppInfo.version() + "\"}");
        }
    }
}
