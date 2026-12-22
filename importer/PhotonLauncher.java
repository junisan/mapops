import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.util.*;

/**
 * Runs Photon as a child process: "import" loads the Nominatim database, any
 * other call serves the API. It exists because the distroless image has no
 * shell to turn environment variables into Photon's command line.
 */
public class PhotonLauncher {
    public static void main(String[] args) throws Exception {
        File photonDir = new File("/photon");
        if (!photonDir.exists()) {
            fail("Directory /photon does not exist");
        }
        if (!photonDir.canWrite()) {
            fail("No write permission to /photon (its owner must match PHOTON_UID:PHOTON_GID)");
        }

        List<String> command = new ArrayList<>();
        command.add("java");
        // Without PHOTON_XMX the JVM takes up to 25% of the host's RAM
        String heap = System.getenv("PHOTON_XMX");
        if (heap != null && !heap.isBlank()) {
            command.add("-Xmx" + heap.trim());
        }
        // Better to exit (and be restarted) than to linger half broken
        command.add("-XX:+ExitOnOutOfMemoryError");
        command.add("-jar");
        command.add("/app/photon.jar");

        int passwordIndex = -1;
        if (args.length > 0 && args[0].trim().equalsIgnoreCase("import")) {
            System.out.println("🔄 Importing from Nominatim...");
            Map<String, String> env = requireEnv(
                "DB_HOST", "DB_PORT", "DB_NAME", "DB_USER", "DB_PASSWORD", "PHOTON_LANGUAGES");
            command.add("import");
            command.addAll(List.of("-host", env.get("DB_HOST")));
            command.addAll(List.of("-port", env.get("DB_PORT")));
            command.addAll(List.of("-database", env.get("DB_NAME")));
            command.addAll(List.of("-user", env.get("DB_USER")));
            command.addAll(List.of("-password", env.get("DB_PASSWORD")));
            passwordIndex = command.size() - 1;
            command.addAll(List.of("-languages", env.get("PHOTON_LANGUAGES")));
        } else {
            System.out.println("🚀 Starting Photon in server mode...");
            command.add("serve");
            // Photon 1.x binds to 127.0.0.1 by default; inside the
            // container it must listen on all interfaces
            command.addAll(List.of("-listen-ip", "0.0.0.0"));
        }
        command.addAll(List.of("-data-dir", "/photon"));

        // Never print credentials
        List<String> printable = new ArrayList<>(command);
        if (passwordIndex >= 0) {
            printable.set(passwordIndex, "********");
        }
        System.out.println("👉 Running command:");
        System.out.println(String.join(" ", printable));

        boolean importing = passwordIndex >= 0;
        ProcessBuilder builder = new ProcessBuilder(command).inheritIO();
        if (importing) {
            builder.redirectOutput(ProcessBuilder.Redirect.PIPE);
        }
        Process photon = builder.start();

        // Docker only signals this process (PID 1): pass SIGTERM on and wait,
        // so that Photon closes its OpenSearch index before the container ends
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            photon.destroy();
            try {
                photon.waitFor();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }));

        boolean imported = importing && printUntilEnd(photon);
        int exitCode = photon.waitFor();
        if (importing && exitCode == 0 && !imported) {
            fail("The import did not finish: see the errors above");
        }
        System.exit(exitCode);
    }

    /**
     * Copies Photon's output to ours. Returns whether the import was complete:
     * Photon logs most errors (a full disk, for one) and still exits with 0, so
     * the only proof is this message, the last thing that an import does.
     */
    private static boolean printUntilEnd(Process photon) throws IOException {
        boolean imported = false;
        try (BufferedReader output = photon.inputReader()) {
            String line;
            while ((line = output.readLine()) != null) {
                System.out.println(line);
                imported |= line.contains("Database has been successfully set up");
            }
        }
        return imported;
    }

    private static Map<String, String> requireEnv(String... names) {
        Map<String, String> values = new HashMap<>();
        List<String> missing = new ArrayList<>();
        for (String name : names) {
            String value = System.getenv(name);
            if (value == null || value.isBlank()) {
                missing.add(name);
            } else {
                values.put(name, value);
            }
        }
        if (!missing.isEmpty()) {
            fail("Missing environment variables: " + String.join(", ", missing));
        }
        return values;
    }

    private static void fail(String message) {
        System.err.println("❌ Error: " + message);
        System.exit(1);
    }
}
