package org.telegram.loom.android;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.ResultReceiver;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.concurrent.CompletableFuture;

public final class FilePickerActivity extends Activity {
    private ResultReceiver receiver;
    private CompletableFuture<Integer> copying;

    static int pick(Context context, String folder, String types, boolean multiple) {
        CompletableFuture<Integer> selection = new CompletableFuture<>();
        ResultReceiver receiver = new ResultReceiver(null) {
            @Override protected void onReceiveResult(int count, Bundle data) { selection.complete(count); }
        };
        context.startActivity(new Intent(context, FilePickerActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra("receiver", receiver).putExtra("folder", folder).putExtra("types", types).putExtra("multiple", multiple));
        return selection.join();
    }

    @SuppressWarnings("unchecked")
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        receiver = getIntent().getParcelableExtra("receiver");
        copying = (CompletableFuture<Integer>) getLastNonConfigurationInstance();
        if (copying != null) finishAfterCopy();
        if (state != null || copying != null) return;
        try {
            open(getIntent().getStringExtra("types"), getIntent().getBooleanExtra("multiple", false));
        } catch (RuntimeException error) {
            complete(-1);
        }
    }

    @Override public Object onRetainNonConfigurationInstance() { return copying; }

    @Override protected void onActivityResult(int request, int code, Intent data) {
        super.onActivityResult(request, code, data);
        if (request != 1) return;
        if (code != RESULT_OK || data == null) {
            complete(code == RESULT_CANCELED ? 0 : -1);
            return;
        }
        // The temporary read grants belong to this activity until it finishes.
        String folder = getIntent().getStringExtra("folder");
        boolean multiple = getIntent().getBooleanExtra("multiple", false);
        ContentResolver resolver = getContentResolver();
        copying = CompletableFuture.supplyAsync(() -> copySelection(resolver, data, folder, multiple));
        finishAfterCopy();
    }

    private void finishAfterCopy() {
        copying.whenComplete((count, error) -> runOnUiThread(() -> {
            if (!isDestroyed()) complete(error == null ? count : -1);
        }));
    }

    @Override protected void onDestroy() {
        if (receiver != null && isFinishing()) receiver.send(0, null);
        super.onDestroy();
    }

    private void complete(int count) {
        receiver.send(count, null);
        receiver = null;
        finish();
    }

    private static int copySelection(ContentResolver resolver, Intent result, String folder, boolean multiple) {
        ClipData items = result.getClipData();
        int count = items == null ? 1 : items.getItemCount();
        if (count < 1 || (!multiple && count > 1)) return -1;
        try {
            for (int i = 0; i < count; i++) {
                Uri uri = items == null ? result.getData() : items.getItemAt(i).getUri();
                copy(resolver, uri, new File(folder, Integer.toString(i)));
            }
            return count;
        } catch (IOException error) {
            return -1;
        }
    }

    private void open(String extensions, boolean multiple) {
        Set<String> types = new LinkedHashSet<>();
        MimeTypeMap map = MimeTypeMap.getSingleton();
        for (String ext : extensions.split(",")) {
            String type = ext.equals("public.image") ? "image/*" : ext.equals("public.movie") ? "video/*" : map.getMimeTypeFromExtension(ext);
            if (type != null) types.add(type);
        }
        boolean images = types.stream().anyMatch(type -> type.startsWith("image/"));
        boolean videos = types.stream().anyMatch(type -> type.startsWith("video/"));
        if (Build.VERSION.SDK_INT >= 33 && (images || videos) && types.stream().allMatch(type -> type.startsWith("image/") || type.startsWith("video/"))) {
            Intent intent = new Intent(MediaStore.ACTION_PICK_IMAGES);
            if (!images || !videos) intent.setType(images ? "image/*" : "video/*");
            if (multiple) intent.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit());
            try {
                startActivityForResult(intent, 1);
                return;
            } catch (ActivityNotFoundException unavailable) {
                types.clear();
                if (images) types.add("image/*");
                if (videos) types.add("video/*");
            }
        }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple);
        if (!types.isEmpty()) intent.putExtra(Intent.EXTRA_MIME_TYPES, types.toArray(new String[0]));
        startActivityForResult(intent, 1);
    }

    private static void copy(ContentResolver resolver, Uri uri, File directory) throws IOException {
        if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) throw new IOException();
        String name = null;
        try (Cursor cursor = resolver.query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
        }
        if (name == null || name.isEmpty() || name.equals(".") || name.equals("..") || name.contains("/") || name.contains("\\")) name = "file";
        if (!name.contains(".")) {
            String ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolver.getType(uri));
            if (ext != null) name += "." + ext;
        }
        if (!directory.mkdirs()) throw new IOException();
        try (InputStream input = resolver.openInputStream(uri)) {
            if (input == null) throw new IOException();
            Files.copy(input, new File(directory, name).toPath());
        }
    }
}
