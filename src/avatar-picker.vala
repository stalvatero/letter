/**
 * Contact picture: desktop stock faces when the session has them,
 * a file, then a circular crop. The saved file is a square PNG; Adw.Avatar
 * clips it to a circle.
 */
public class Mail.ContactPhotos : Object {
    public static string directory () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-avatars");
    }

    public static string? file_for (string name) {
        if (name.length == 0 || name.contains ("/") || name.contains ("\\") || name.contains (".."))
            return null;
        var path = Path.build_filename (directory (), name);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;
        return path;
    }

    public static Gdk.Texture? texture (string name) {
        var path = file_for (name);
        if (path == null)
            return null;
        try {
            return Gdk.Texture.from_filename (path);
        } catch (Error e) {
            return null;
        }
    }

    /* Empty names must share one color. Adw.Avatar otherwise picks a new
     * color for every widget, so the chooser and the card disagree. */
    public static void paint (Adw.Avatar avatar, string name, string photo) {
        var named = name.strip ();
        avatar.show_initials = named.length > 0;
        avatar.text = named.length > 0 ? named : "letter-contact";
        avatar.custom_image = photo.length > 0 ? texture (photo) : null;
    }

    public static string? store (Gdk.Pixbuf pixbuf) {
        var dir = directory ();
        DirUtils.create_with_parents (dir, 0700);
        var name = Uuid.string_random () + ".png";
        try {
            pixbuf.save (Path.build_filename (dir, name), "png");
        } catch (Error e) {
            warning ("Save contact picture: %s", e.message);
            return null;
        }
        return name;
    }
}

public class Mail.AvatarChooser : Adw.Dialog {
    /** Basename inside the contact-avatars directory, or "" to clear. */
    public signal void selected (string photo);

    private enum Pick {
        NONE,
        INITIALS,
        STOCK
    }

    private string display_name;
    private Pick choice = Pick.NONE;
    private string stock_path = "";
    private Gtk.Button? marked;
    private Gtk.Button use_button;

    public AvatarChooser (string display_name) {
        this.display_name = display_name;
        title = _("Choose picture");
        content_width = 520;
        content_height = 560;

        var flow = new Gtk.FlowBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            homogeneous = true,
            min_children_per_line = 4,
            max_children_per_line = 4,
            column_spacing = 12,
            row_spacing = 12,
            margin_top = 12,
            margin_bottom = 16,
            margin_start = 16,
            margin_end = 16,
            valign = Gtk.Align.START,
            vexpand = false,
            hexpand = true,
        };
        flow.append (file_tile ());
        flow.append (initials_tile ());
        foreach (var path in stock_faces ())
            flow.append (face_tile (path));

        /* A lone row inside the scrolled window was stretched to the dialog
         * height, so the hover became a tall bar. Keep the tiles at the top. */
        var host = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
        };
        host.append (flow);

        var close_button = new Gtk.Button.with_label (_("Close")) {
            valign = Gtk.Align.CENTER,
        };
        close_button.clicked.connect (() => close ());
        this.use_button = new Gtk.Button.with_label (_("Select")) {
            valign = Gtk.Align.CENTER,
            sensitive = false,
        };
        this.use_button.add_css_class ("suggested-action");
        this.use_button.clicked.connect (confirm);
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("Choose picture"), ""),
        };
        header.pack_start (close_button);
        header.pack_end (this.use_button);
        var view = new Adw.ToolbarView () {
            content = new Gtk.ScrolledWindow () {
                child = host,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vexpand = true,
            },
        };
        view.add_top_bar (header);
        child = view;
    }

    private void mark (Gtk.Button button) {
        if (this.marked != null)
            this.marked.remove_css_class ("contact-face-on");
        this.marked = button;
        button.add_css_class ("contact-face-on");
        this.use_button.sensitive = true;
    }

    private void confirm () {
        if (this.choice == Pick.INITIALS) {
            selected ("");
            close ();
            return;
        }
        if (this.choice != Pick.STOCK || this.stock_path.length == 0)
            return;
        try {
            var pixbuf = new Gdk.Pixbuf.from_file (this.stock_path);
            var saved = ContactPhotos.store (limit_size (pixbuf, 512));
            if (saved == null)
                return;
            selected (saved);
            close ();
        } catch (Error e) {
            warning ("Stock picture: %s", e.message);
        }
    }

    private Gtk.Widget file_tile () {
        var icon = new Gtk.Image.from_icon_name (Utils.icon ("folder-symbolic")) {
            pixel_size = 28,
        };
        var label = new Gtk.Label (_("Choose file…")) {
            wrap = true,
            justify = Gtk.Justification.CENTER,
            max_width_chars = 12,
        };
        label.add_css_class ("caption");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
        };
        box.append (icon);
        box.append (label);
        var button = tile_button (box);
        button.clicked.connect (() => choose_file.begin ());
        return button;
    }

    private Gtk.Widget initials_tile () {
        var avatar = new Adw.Avatar (64, "", true);
        ContactPhotos.paint (avatar, this.display_name, "");
        var button = tile_button (avatar);
        button.tooltip_text = _("Use initials");
        button.clicked.connect (() => {
            this.choice = Pick.INITIALS;
            this.stock_path = "";
            mark (button);
        });
        return button;
    }

    private Gtk.Widget face_tile (string path) {
        Gdk.Texture texture;
        try {
            texture = Gdk.Texture.from_filename (path);
        } catch (Error e) {
            return new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        }
        var avatar = new Adw.Avatar (64, "", false) {
            custom_image = texture,
        };
        var button = tile_button (avatar);
        button.tooltip_text = Path.get_basename (path);
        button.clicked.connect (() => {
            this.choice = Pick.STOCK;
            this.stock_path = path;
            mark (button);
        });
        return button;
    }

    private static Gtk.Button tile_button (Gtk.Widget child) {
        var button = new Gtk.Button () {
            child = child,
            width_request = 96,
            height_request = 96,
            hexpand = false,
            vexpand = false,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        button.add_css_class ("flat");
        button.add_css_class ("contact-face-tile");
        return button;
    }

    private async void choose_file () {
        var parent = get_root () as Gtk.Window;
        var dialog = new Gtk.FileDialog () {
            title = _("Choose picture"),
        };
        var filters = new ListStore (typeof (Gtk.FileFilter));
        var filter = new Gtk.FileFilter () {
            name = _("Pictures"),
        };
        filter.add_pixbuf_formats ();
        filters.append (filter);
        dialog.filters = filters;
        dialog.default_filter = filter;
        File file;
        try {
            file = yield dialog.open (parent, null);
        } catch (Error e) {
            return;
        }
        Gdk.Pixbuf pixbuf;
        try {
            string? etag = null;
            var bytes = file.load_bytes (null, out etag);
            var stream = new MemoryInputStream.from_bytes (bytes);
            pixbuf = yield load_pixbuf (stream);
        } catch (Error e) {
            warning ("Open picture: %s", e.message);
            return;
        }
        var crop = new AvatarCropDialog (limit_size (pixbuf, 1600));
        crop.cropped.connect ((name) => {
            selected (name);
            close ();
        });
        var host = get_root () as Gtk.Widget;
        if (host != null)
            crop.present (host);
    }

    private static async Gdk.Pixbuf load_pixbuf (InputStream stream) throws Error {
        SourceFunc resume = load_pixbuf.callback;
        Gdk.Pixbuf? pixbuf = null;
        Error? err = null;
        new Thread<void*> ("letter-contact-picture", () => {
            try {
                pixbuf = new Gdk.Pixbuf.from_stream (stream, null);
            } catch (Error e) {
                err = e;
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (err != null || pixbuf == null)
            throw err ?? new IOError.FAILED ("empty picture");
        return pixbuf;
    }

    private static Gdk.Pixbuf limit_size (Gdk.Pixbuf src, int max_edge) {
        if (src.width <= max_edge && src.height <= max_edge)
            return src;
        double scale = (double) max_edge / double.max (src.width, src.height);
        int width = int.max (1, (int) (src.width * scale + 0.5));
        int height = int.max (1, (int) (src.height * scale + 0.5));
        return src.scale_simple (width, height, Gdk.InterpType.BILINEAR);
    }

    private static string[] stock_faces () {
        var found = new GenericArray<string> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        /* Native installs read /usr. The Flatpak ships without host-os, so
         * /run/host stays empty unless the user grants it with
         * `flatpak override --filesystem=host-os:ro`. */
        string[] dirs = {
            "/usr/share/plasma/avatars",
            "/run/host/usr/share/plasma/avatars",
            "/usr/share/plasma/avatars/photos",
            "/run/host/usr/share/plasma/avatars/photos",
            "/usr/share/gnome-control-center/pixmaps/faces",
            "/run/host/usr/share/gnome-control-center/pixmaps/faces",
            "/usr/share/pixmaps/faces",
            "/run/host/usr/share/pixmaps/faces",
        };
        foreach (var dir in dirs) {
            var batch = new GenericArray<string> ();
            collect_images (dir, batch);
            for (uint i = 0; i < batch.length; i++) {
                var file_name = Path.get_basename (batch[i]);
                if (seen.contains (file_name))
                    continue;
                seen.set (file_name, 1);
                found.add (batch[i]);
            }
        }
        string[] paths = new string[found.length];
        for (uint i = 0; i < found.length; i++)
            paths[i] = found[i];
        return paths;
    }

    private static void collect_images (string dir_path, GenericArray<string> into) {
        if (!FileUtils.test (dir_path, FileTest.IS_DIR))
            return;
        var names = new GenericArray<string> ();
        try {
            var dir = Dir.open (dir_path);
            string? name = null;
            while ((name = dir.read_name ()) != null) {
                var lower = name.down ();
                if (lower.has_suffix (".png") || lower.has_suffix (".jpg") || lower.has_suffix (".jpeg"))
                    names.add (name);
            }
        } catch (Error e) {
            return;
        }
        names.sort ((a, b) => a.collate (b));
        for (uint i = 0; i < names.length; i++)
            into.add (Path.build_filename (dir_path, names[i]));
    }
}

public class Mail.AvatarCropDialog : Adw.Dialog {
    public signal void cropped (string photo);

    private const int VIEW = 280;
    private const double INSET = 18;

    private Gdk.Pixbuf pixbuf;
    private Gtk.DrawingArea area;
    private double pan_x;
    private double pan_y;
    private double extra;
    private double cover;
    private double drag_x;
    private double drag_y;

    public AvatarCropDialog (Gdk.Pixbuf pixbuf) {
        this.pixbuf = pixbuf;
        title = _("Crop picture");
        content_width = 360;
        content_height = 420;
        double diameter = VIEW - INSET * 2;
        this.cover = diameter / double.min (pixbuf.width, pixbuf.height);
        this.extra = 0;
        center ();

        this.area = new Gtk.DrawingArea () {
            content_width = VIEW,
            content_height = VIEW,
            halign = Gtk.Align.CENTER,
            width_request = VIEW,
            height_request = VIEW,
        };
        this.area.set_draw_func ((drawing, cr, width, height) => draw (cr, width, height));
        var drag = new Gtk.GestureDrag ();
        drag.drag_begin.connect ((x, y) => {
            this.drag_x = this.pan_x;
            this.drag_y = this.pan_y;
        });
        drag.drag_update.connect ((dx, dy) => {
            this.pan_x = this.drag_x + dx;
            this.pan_y = this.drag_y + dy;
            clamp ();
            this.area.queue_draw ();
        });
        this.area.add_controller (drag);

        var zoom_scale = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0, 1, 0.02) {
            draw_value = false,
            hexpand = true,
        };
        zoom_scale.set_value (0);
        zoom_scale.adjustment.notify["value"].connect (() => {
            double old = zoom ();
            double icx = this.pan_x + this.pixbuf.width * old / 2.0;
            double icy = this.pan_y + this.pixbuf.height * old / 2.0;
            this.extra = zoom_scale.adjustment.value;
            double next = zoom ();
            this.pan_x = icx - this.pixbuf.width * next / 2.0;
            this.pan_y = icy - this.pixbuf.height * next / 2.0;
            clamp ();
            this.area.queue_draw ();
        });

        var hint = new Gtk.Label (_("Drag to frame the picture")) {
            margin_top = 12,
        };
        hint.add_css_class ("dim-label");
        hint.add_css_class ("caption");

        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_start = 16,
            margin_end = 16,
            margin_bottom = 16,
        };
        page.append (hint);
        page.append (this.area);
        var zoom_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 4,
        };
        var zoom_label = new Gtk.Label (_("Zoom"));
        zoom_label.add_css_class ("dim-label");
        zoom_row.append (zoom_label);
        zoom_row.append (zoom_scale);
        page.append (zoom_row);

        var cancel = new Gtk.Button.with_label (_("Cancel")) {
            valign = Gtk.Align.CENTER,
        };
        cancel.clicked.connect (() => close ());
        var use = new Gtk.Button.with_label (_("Set picture")) {
            valign = Gtk.Align.CENTER,
        };
        use.add_css_class ("suggested-action");
        use.clicked.connect (commit);
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("Crop picture"), ""),
        };
        header.pack_start (cancel);
        header.pack_end (use);
        var view = new Adw.ToolbarView () {
            content = page,
        };
        view.add_top_bar (header);
        child = view;
    }

    private double zoom () {
        return this.cover * (1.0 + this.extra * 2.0);
    }

    private void center () {
        double z = zoom ();
        this.pan_x = (VIEW - this.pixbuf.width * z) / 2.0;
        this.pan_y = (VIEW - this.pixbuf.height * z) / 2.0;
        clamp ();
    }

    private void clamp () {
        double z = zoom ();
        double left = INSET;
        double top = INSET;
        double right = VIEW - INSET;
        double bottom = VIEW - INSET;
        double width = this.pixbuf.width * z;
        double height = this.pixbuf.height * z;
        if (this.pan_x > left)
            this.pan_x = left;
        if (this.pan_y > top)
            this.pan_y = top;
        if (this.pan_x + width < right)
            this.pan_x = right - width;
        if (this.pan_y + height < bottom)
            this.pan_y = bottom - height;
    }

    private void draw (Cairo.Context cr, int width, int height) {
        cr.set_source_rgb (0.12, 0.12, 0.12);
        cr.paint ();
        double z = zoom ();
        cr.save ();
        cr.translate (this.pan_x, this.pan_y);
        cr.scale (z, z);
        Gdk.cairo_set_source_pixbuf (cr, this.pixbuf, 0, 0);
        cr.paint ();
        cr.restore ();

        double cx = width / 2.0;
        double cy = height / 2.0;
        double radius = (double.min (width, height) / 2.0) - INSET;
        cr.set_fill_rule (Cairo.FillRule.EVEN_ODD);
        cr.rectangle (0, 0, width, height);
        cr.arc (cx, cy, radius, 0, 2 * Math.PI);
        cr.set_source_rgba (0, 0, 0, 0.55);
        cr.fill ();
        cr.set_source_rgba (1, 1, 1, 0.92);
        cr.set_line_width (2);
        cr.arc (cx, cy, radius, 0, 2 * Math.PI);
        cr.stroke ();
    }

    private void commit () {
        double z = zoom ();
        double src_x = (INSET - this.pan_x) / z;
        double src_y = (INSET - this.pan_y) / z;
        double src_size = (VIEW - INSET * 2) / z;
        if (src_size < 1)
            return;
        const int SIZE = 256;
        var dest = new Gdk.Pixbuf (Gdk.Colorspace.RGB, this.pixbuf.has_alpha, 8, SIZE, SIZE);
        dest.fill (0x00000000);
        double scale = SIZE / src_size;
        this.pixbuf.scale (
            dest, 0, 0, SIZE, SIZE,
            -src_x * scale, -src_y * scale,
            scale, scale,
            Gdk.InterpType.BILINEAR
        );
        var name = ContactPhotos.store (dest);
        if (name == null)
            return;
        cropped (name);
        close ();
    }
}
