if [ "$(command -v link.exe 2>/dev/null)" -ef /usr/bin/link.exe ]; then
    msvc_folders=$PATH:
    while [ -n "$msvc_folders" ]; do
        msvc_folder=${msvc_folders%%:*}
        msvc_folders=${msvc_folders#*:}
        if [ -n "$msvc_folder" ] && [ -f "$msvc_folder/link.exe" ] && [ -f "$msvc_folder/cl.exe" ]; then
            PATH="$msvc_folder:$PATH"
            break
        fi
    done
    unset msvc_folder msvc_folders
fi
