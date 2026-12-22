package org.telegram.platform.isolated;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Binder;
import android.os.Build;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.os.RemoteException;
import java.io.IOException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

public final class IsolatedServiceConnection extends Binder implements ServiceConnection, IBinder.DeathRecipient {
    private static final int USER_RANGE = 100000;
    private static final int FIRST_ISOLATED = 90000;
    private static final int LAST_ISOLATED = 99999;
    private static final long EXIT_SECONDS = 2;
    private static Context context;

    private final CountDownLatch gone = new CountDownLatch(1);
    private ParcelFileDescriptor helperEnd;
    private IBinder helper;
    private boolean isEnded;

    private IsolatedServiceConnection(int helperEnd) { this.helperEnd = ParcelFileDescriptor.adoptFd(helperEnd); }

    public static void install(Context context) {
        IsolatedServiceConnection.context = context.getApplicationContext();
        attach();
    }

    private static native void attach();

    private static IsolatedServiceConnection open(String name, int helperEnd) {
        IsolatedServiceConnection connection = new IsolatedServiceConnection(helperEnd);
        if (connection.bind(new ComponentName(context, IsolatedServiceConnection.class.getPackage().getName() + "." + name))) return connection;
        connection.end();
        return null;
    }

    private boolean bind(ComponentName component) {
        try {
            ServiceInfo service = context.getPackageManager().getServiceInfo(component, 0);
            if (service.exported || (service.flags & ServiceInfo.FLAG_ISOLATED_PROCESS) == 0) return false;
            Intent intent = new Intent().setComponent(component);
            if (Build.VERSION.SDK_INT < 29) return context.bindService(intent, this, Context.BIND_AUTO_CREATE);
            return context.bindService(intent, Context.BIND_AUTO_CREATE, Runnable::run, this);
        } catch (PackageManager.NameNotFoundException | RuntimeException unavailable) {
            return false;
        }
    }

    private void end() {
        synchronized (this) {
            if (isEnded) return;
            isEnded = true;
            closeHelperEnd();
            if (helper == null) gone.countDown();
        }
        try {
            context.unbindService(this);
        } catch (IllegalArgumentException ignored) {
        }
    }

    private void awaitExit() throws InterruptedException { gone.await(EXIT_SECONDS, TimeUnit.SECONDS); }

    private void closeHelperEnd() {
        try {
            if (helperEnd != null) helperEnd.close();
        } catch (IOException ignored) {
        }
        helperEnd = null;
    }

    @Override
    public void onServiceConnected(ComponentName name, IBinder binder) {
        Parcel data = Parcel.obtain();
        try {
            synchronized (this) {
                if (isEnded || helper != null) return;
                binder.linkToDeath(this, 0);
                helper = binder;
            }
            data.writeStrongBinder(this);
            binder.transact(IsolatedHelperService.CHANNEL, data, null, IBinder.FLAG_ONEWAY);
        } catch (RemoteException dead) {
            end();
        } finally {
            data.recycle();
        }
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code != IsolatedHelperService.CHANNEL) return super.onTransact(code, data, reply, flags);
        int user = Binder.getCallingUid() % USER_RANGE;
        synchronized (this) {
            if (helperEnd == null || reply == null || user < FIRST_ISOLATED || user > LAST_ISOLATED) return false;
            reply.writeFileDescriptor(helperEnd.getFileDescriptor());
            closeHelperEnd();
        }
        return true;
    }

    @Override
    public void binderDied() {
        gone.countDown();
        end();
    }

    @Override
    public void onServiceDisconnected(ComponentName name) { end(); }

    @Override
    public void onBindingDied(ComponentName name) { end(); }

    @Override
    public void onNullBinding(ComponentName name) { end(); }
}
