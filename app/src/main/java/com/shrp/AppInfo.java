package com.shrp;

import java.io.InputStream;
import java.net.InetAddress;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Properties;

/** Reads version + healthy flag (set at build time) and server details. */
public final class AppInfo {
    private static final Properties P = new Properties();
    static {
        try (InputStream in = AppInfo.class.getResourceAsStream("/app.properties")) {
            if (in != null) P.load(in);
        } catch (Exception ignored) { }
    }
    public static String version() { return P.getProperty("version", "unknown"); }
    public static boolean healthy() { return Boolean.parseBoolean(P.getProperty("healthy", "true")); }
    public static String host() {
        try { return InetAddress.getLocalHost().getHostName(); } catch (Exception e) { return "unknown"; }
    }
    public static String color() {
        try { return Files.readString(Path.of("/etc/shrp/color")).trim(); } catch (Exception e) { return "unknown"; }
    }
    private AppInfo() { }
}
