package com.shrp;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.*;
import java.io.IOException;

/** Returns the deployed version - Jenkins checks this after deploy. */
@WebServlet("/version")
public class VersionServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        resp.setContentType("application/json");
        resp.getWriter().write("{\"version\":\"" + AppInfo.version() + "\"}");
    }
}
