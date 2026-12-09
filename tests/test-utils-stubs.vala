/* Minimal Mail.Utils for unit tests that compile account.vala, account-row.vala
 * or conversation.vala without the whole of utils.vala (and its EDS/WebKit
 * dependencies). Keep behaviour close to the real helpers: tests only need the
 * stock fallback names and plain-text display strings. */
namespace Mail.Utils {
    public static string icon (string name) {
        if (name == null || name.length == 0)
            return name ?? "";
        var base_name = name.has_prefix ("letter-") ? name.substring (7) : name;
        if (base_name.has_suffix ("-symbolic"))
            base_name = base_name.substring (0, base_name.length - 9);
        if (base_name.has_suffix ("-on-accent"))
            base_name = base_name.substring (0, base_name.length - 10);
        return base_name + "-symbolic";
    }

    public static string display_address (string? from) {
        if (from == null || from.strip ().length == 0)
            return "Unknown sender";
        var lt = from.index_of_char ('<');
        if (lt > 0) {
            var name = from.substring (0, lt).strip ().replace ("\"", "");
            if (name.length > 0)
                return name;
        }
        return from.strip ();
    }

    public static string display_address_list (string? raw) {
        if (raw == null || raw.strip ().length == 0)
            return "";
        var builder = new StringBuilder ();
        foreach (var part in raw.split (",")) {
            if (part.strip ().length == 0)
                continue;
            if (builder.len > 0)
                builder.append (", ");
            builder.append (display_address (part));
        }
        return builder.str;
    }

    public static bool preview_is_human_text (string? raw) {
        return raw != null && raw.strip ().length > 0 && raw.validate ();
    }
}
