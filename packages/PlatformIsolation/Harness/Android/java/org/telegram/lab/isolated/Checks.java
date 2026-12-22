package org.telegram.lab.isolated;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.os.Bundle;
import android.system.Os;
import java.io.File;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.nio.file.Files;
import org.telegram.platform.isolated.IsolatedServiceConnection;

public final class Checks extends Instrumentation {
    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override
    public void onStart() {
        Bundle report = new Bundle();
        try (ServerSocket listener = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))) {
            Context context = getTargetContext();
            File secret = new File(context.getFilesDir(), "private.txt");
            File result = new File(context.getFilesDir(), "result.txt");
            Files.write(secret.toPath(), "private".getBytes());
            Os.setenv("TG_PRIVATE_FILE", secret.getPath(), true);
            Os.setenv("TG_RESULT_FILE", result.getPath(), true);
            Os.setenv("TG_PORT", String.valueOf(listener.getLocalPort()), true);
            System.loadLibrary("IsolatedFixtureHelper");
            IsolatedServiceConnection.install(context);
            run();
            report.putString(REPORT_KEY_STREAMRESULT, new String(Files.readAllBytes(result.toPath())));
        } catch (Throwable failure) {
            report.putString(REPORT_KEY_STREAMRESULT, "FAIL " + failure + "\n");
        }
        finish(Activity.RESULT_OK, report);
    }

    private static native void run();
}
