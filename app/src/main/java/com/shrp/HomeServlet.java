package com.shrp;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.*;
import java.io.IOException;

/** Home page: shows version, color and server - visual proof of blue/green. */
@WebServlet("")
public class HomeServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        resp.setContentType("text/html");
        resp.getWriter().write(
            "<h1>shrp app</h1>"
          + "<p>version: <b>" + AppInfo.version() + "</b></p>"
          + "<p>color: <b>" + AppInfo.color() + "</b></p>"
          + "<p>server: " + AppInfo.host() + "</p>");
    }
}
