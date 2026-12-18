# Adds one GNOME Online Accounts provider (argv[1], e.g. "google") without
# the provider list: Letter runs it on the host with `python3 -I -c`.
# Only the standard library and the host's own GOA, GTK 4 and libadwaita,
# reached through ctypes; nothing here is bundled into Letter.
#
# Exit codes: 0 added (the account's D-Bus path on stdout), 3 dismissed,
# 5 the account already exists, 6 other error (message on stderr),
# 4 this host cannot do it (Letter then opens the Online Accounts window).
import ctypes
import os
import sys

# The sign-in opens the browser, and a browser started here would inherit
# Letter's stdout/stderr pipes and keep them open after this script ends:
# Letter, reading to the end, would wait until the browser quits. Children
# get /dev/null; the result goes through private copies (os.dup is
# close-on-exec), closed when the script exits.
result_out = os.fdopen(os.dup(1), "w")
result_err = os.fdopen(os.dup(2), "w")
_null = os.open(os.devnull, os.O_RDWR)
os.dup2(_null, 1)
os.dup2(_null, 2)
os.close(_null)
sys.stdout = result_out
sys.stderr = result_err

P = ctypes.c_void_p


def load(name):
    # RTLD_GLOBAL: GtkBuilder finds a template's types (AdwEntryRow's own
    # children…) by looking up their *_get_type symbols in the process; with
    # ctypes' default RTLD_LOCAL that lookup fails and the dialog crashes.
    try:
        return ctypes.CDLL(name, mode=ctypes.RTLD_GLOBAL)
    except OSError:
        sys.exit(4)


# GOA 3.50 and later (GTK 4, asynchronous add_account) only.
backend = load("libgoa-backend-1.0.so.2")
goa = load("libgoa-1.0.so.0")
adw = load("libadwaita-1.so.0")
gtk = load("libgtk-4.so.1")
glib = load("libglib-2.0.so.0")
gio = load("libgio-2.0.so.0")
if not hasattr(backend, "goa_provider_add_account_finish"):
    sys.exit(4)


class GError(ctypes.Structure):
    _fields_ = [("domain", ctypes.c_uint32), ("code", ctypes.c_int), ("message", ctypes.c_char_p)]


Done = ctypes.CFUNCTYPE(None, P, P, P)
for fn, res, args in [
    (backend.goa_provider_get_for_provider_type, P, [ctypes.c_char_p]),
    (backend.goa_provider_add_account, None, [P, P, P, P, Done, P]),
    (backend.goa_provider_add_account_finish, P, [P, P, ctypes.POINTER(P)]),
    (goa.goa_client_new_sync, P, [P, ctypes.POINTER(P)]),
    (goa.goa_error_quark, ctypes.c_uint32, []),
    (gio.g_io_error_quark, ctypes.c_uint32, []),
    (gtk.gtk_window_new, P, []),
    (glib.g_main_loop_new, P, [P, ctypes.c_int]),
    (glib.g_main_loop_run, None, [P]),
    (glib.g_main_loop_quit, None, [P]),
    (glib.g_set_prgname, None, [ctypes.c_char_p]),
    (gio.g_dbus_object_get_object_path, ctypes.c_char_p, [P]),
]:
    fn.restype = res
    fn.argtypes = args

glib.g_set_prgname(b"io.github.stalvatero.Letter")
adw.adw_init()
error = P()
client = goa.goa_client_new_sync(None, ctypes.byref(error))
provider = backend.goa_provider_get_for_provider_type(
    (sys.argv[1] if len(sys.argv) > 1 else "google").encode())
if not client or not provider:
    sys.exit(4)

# The sign-in dialog needs a parent; it is never shown.
parent = gtk.gtk_window_new()
loop = glib.g_main_loop_new(None, 0)
status = [6]


def finished(source, result, data):
    failure = P()
    account = backend.goa_provider_add_account_finish(source, result, ctypes.byref(failure))
    if account:
        print(gio.g_dbus_object_get_object_path(account).decode())
        status[0] = 0
    elif failure:
        e = ctypes.cast(failure, ctypes.POINTER(GError)).contents
        goa_error = e.domain == goa.goa_error_quark()
        cancelled = e.domain == gio.g_io_error_quark() and e.code == 19  # G_IO_ERROR_CANCELLED
        if cancelled or (goa_error and e.code == 2):  # GOA_ERROR_DIALOG_DISMISSED
            status[0] = 3
        elif goa_error and e.code == 3:  # GOA_ERROR_ACCOUNT_EXISTS
            status[0] = 5
        else:
            print((e.message or b"").decode(errors="replace"), file=sys.stderr)
    glib.g_main_loop_quit(loop)


callback = Done(finished)
backend.goa_provider_add_account(provider, client, parent, None, callback, None)
glib.g_main_loop_run(loop)
result_out.flush()
result_err.flush()
sys.exit(status[0])
