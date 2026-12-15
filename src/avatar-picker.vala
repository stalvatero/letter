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

    /* Besides a file name, a photo can name a drawing kept in Letter:
     * initials on one of Adwaita's avatar colours, or a bundled avatar. */
    public const string INITIALS_PREFIX = "initials:";
    public const string STOCK_PREFIX = "stock:";
    public const string[] STOCK = {
        "cat", "dog", "fox", "bear", "panda", "rabbit",
        "owl", "penguin", "frog", "koala", "lion", "mouse",
    };

    /* Adwaita's avatar palette (top, bottom, initials), color1…color14. */
    private const string[] PALETTE = {
        "#83b6ec", "#337fdc", "#cfe1f5", "#7ad9f1", "#0f9ac8", "#caeaf2",
        "#8de6b1", "#29ae74", "#cef8d8", "#b5e98a", "#6ab85b", "#e6f9d7",
        "#f8e359", "#d29d09", "#f9f4e1", "#ffcb62", "#d68400", "#ffead1",
        "#ffa95a", "#ed5b00", "#ffe5c5", "#f78773", "#e62d42", "#f8d2ce",
        "#e973ab", "#e33b6a", "#fac7de", "#cb78d4", "#9945b5", "#e7c2e8",
        "#9e91e8", "#7a59ca", "#d5d2f5", "#e3cf9c", "#b08952", "#f2eade",
        "#be916d", "#785336", "#e5d6ca", "#c0bfbc", "#6e6d71", "#d8d7d3",
    };
    public const int COLORS = 14;

    /* The colour Adw.Avatar gives this name on its own (1-based). */
    public static int default_color (string name) {
        return (int) (str_hash (name) % COLORS) + 1;
    }

    public static string stock_title (string id) {
        switch (id) {
        case "cat": return _("Cat");
        case "dog": return _("Dog");
        case "fox": return _("Fox");
        case "bear": return _("Bear");
        case "panda": return _("Panda");
        case "rabbit": return _("Rabbit");
        case "owl": return _("Owl");
        case "penguin": return _("Penguin");
        case "frog": return _("Frog");
        case "koala": return _("Koala");
        case "lion": return _("Lion");
        case "mouse": return _("Mouse");
        }
        return id;
    }

    /* Empty names must share one color. Adw.Avatar otherwise picks a new
     * color for every widget, so the chooser and the card disagree. */
    public static void paint (Adw.Avatar avatar, string name, string photo) {
        var named = name.strip ();
        avatar.show_initials = named.length > 0;
        avatar.text = named.length > 0 ? named : "letter-contact";
        avatar.custom_image = photo.length > 0 ? paintable (avatar, named, photo) : null;
    }

    public static Gdk.Paintable? paintable (Gtk.Widget widget, string name, string photo) {
        if (photo.has_prefix (STOCK_PREFIX)) {
            var id = photo.substring (STOCK_PREFIX.length);
            if (!(id in STOCK))
                return null;
            var file = File.new_for_uri ("resource:///io/github/stalvatero/Letter/avatars/%s.svg".printf (id));
            return new Gtk.IconPaintable.for_file (file, 256, 1);
        }
        if (photo.has_prefix (INITIALS_PREFIX)) {
            var color = int.parse (photo.substring (INITIALS_PREFIX.length));
            if (color < 1 || color > COLORS)
                return null;
            return initials (widget, name, color);
        }
        return texture (photo);
    }

    /* Initials drawn as Adw.Avatar draws them, on a chosen colour. */
    public static Gdk.Paintable initials (Gtk.Widget widget, string name, int color) {
        const float SIZE = 256;
        var top = Gdk.RGBA ();
        var bottom = Gdk.RGBA ();
        var ink = Gdk.RGBA ();
        top.parse (PALETTE[(color - 1) * 3]);
        bottom.parse (PALETTE[(color - 1) * 3 + 1]);
        ink.parse (PALETTE[(color - 1) * 3 + 2]);
        var snapshot = new Gtk.Snapshot ();
        var rect = Graphene.Rect ().init (0, 0, SIZE, SIZE);
        Gsk.ColorStop[] stops = {
            { 0, top },
            { 1, bottom },
        };
        snapshot.append_linear_gradient (
            rect, Graphene.Point ().init (0, 0), Graphene.Point ().init (0, SIZE), stops);
        var text = initials_of (name);
        if (text.length > 0) {
            var layout = widget.create_pango_layout (text);
            var font = new Pango.FontDescription ();
            font.set_weight (Pango.Weight.BOLD);
            font.set_absolute_size (SIZE * 0.36 * Pango.SCALE);
            layout.set_font_description (font);
            int width, height;
            layout.get_pixel_size (out width, out height);
            snapshot.translate (Graphene.Point ().init ((SIZE - width) / 2, (SIZE - height) / 2));
            snapshot.append_layout (layout, ink);
        }
        return snapshot.to_paintable (Graphene.Size () { width = SIZE, height = SIZE });
    }

    /* First letter of the first and of the last word, as Adwaita does. */
    private static string initials_of (string name) {
        var words = new GenericArray<string> ();
        foreach (var word in name.strip ().split_set (" \t\n"))
            if (word.length > 0)
                words.add (word);
        if (words.length == 0)
            return "";
        var text = words[0].get_char (0).toupper ().to_string ();
        if (words.length > 1)
            text += words[words.length - 1].get_char (0).toupper ().to_string ();
        return text;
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
    /** Basename inside the contact-avatars directory, a drawing token, or "" for Letter's initials. */
    public signal void selected (string photo);

    private string display_name;
    private string choice;
    private bool chosen;
    private Gtk.Button? marked;
    private Gtk.Button use_button;

    /* A fixed 4×4 grid: a file and three initials colours, then twelve
     * avatars drawn for Letter. */
    public AvatarChooser (string display_name, string current = "") {
        this.display_name = display_name.strip ();
        this.choice = current;
        title = _("Choose picture");
        content_width = 480;

        var grid = new Gtk.Grid () {
            column_spacing = 10,
            row_spacing = 10,
            column_homogeneous = true,
            row_homogeneous = true,
            margin_top = 16,
            margin_bottom = 20,
            margin_start = 20,
            margin_end = 20,
            halign = Gtk.Align.CENTER,
        };
        grid.attach (file_tile (), 0, 0);
        var base_color = ContactPhotos.default_color (this.display_name.length > 0 ? this.display_name : "letter-contact");
        grid.attach (initials_tile (""), 1, 0);
        grid.attach (initials_tile (ContactPhotos.INITIALS_PREFIX + shifted (base_color, 5).to_string ()), 2, 0);
        grid.attach (initials_tile (ContactPhotos.INITIALS_PREFIX + shifted (base_color, 9).to_string ()), 3, 0);
        for (int i = 0; i < ContactPhotos.STOCK.length; i++)
            grid.attach (stock_tile (ContactPhotos.STOCK[i]), i % 4, 1 + i / 4);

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
            content = grid,
        };
        view.add_top_bar (header);
        child = view;
    }

    private static int shifted (int color, int by) {
        return (color - 1 + by) % ContactPhotos.COLORS + 1;
    }

    private void mark (Gtk.Button button, string photo) {
        if (this.marked != null)
            this.marked.remove_css_class ("contact-face-on");
        this.marked = button;
        this.choice = photo;
        this.chosen = true;
        button.add_css_class ("contact-face-on");
        this.use_button.sensitive = true;
    }

    private void confirm () {
        if (!this.chosen)
            return;
        selected (this.choice);
        close ();
    }

    /* The picture in use starts marked; Select waits for a new pick. */
    private Gtk.Button choice_tile (Gtk.Widget child, string photo, string tooltip) {
        var button = tile_button (child);
        button.tooltip_text = tooltip;
        if (photo == this.choice && this.marked == null) {
            this.marked = button;
            button.add_css_class ("contact-face-on");
        }
        button.clicked.connect (() => mark (button, photo));
        /* A double click picks and closes. */
        var twice = new Gtk.GestureClick ();
        twice.pressed.connect ((n) => {
            if (n == 2) {
                mark (button, photo);
                confirm ();
            }
        });
        button.add_controller (twice);
        return button;
    }

    private Gtk.Widget file_tile () {
        var icon = new Gtk.Image.from_icon_name (Utils.icon ("folder-symbolic")) {
            pixel_size = 24,
        };
        var label = new Gtk.Label (_("Choose file…")) {
            wrap = true,
            justify = Gtk.Justification.CENTER,
            max_width_chars = 10,
        };
        label.add_css_class ("caption");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
        };
        box.append (icon);
        box.append (label);
        var button = tile_button (box);
        button.add_css_class ("contact-face-file");
        button.clicked.connect (() => choose_file.begin ());
        return button;
    }

    private Gtk.Widget initials_tile (string photo) {
        var avatar = new Adw.Avatar (72, "", true);
        ContactPhotos.paint (avatar, this.display_name, photo);
        return choice_tile (avatar, photo, photo.length == 0 ? _("Use initials") : _("Initials in another colour"));
    }

    private Gtk.Widget stock_tile (string id) {
        var photo = ContactPhotos.STOCK_PREFIX + id;
        var avatar = new Adw.Avatar (72, "", false);
        avatar.custom_image = ContactPhotos.paintable (avatar, "", photo);
        return choice_tile (avatar, photo, ContactPhotos.stock_title (id));
    }

    private static Gtk.Button tile_button (Gtk.Widget child) {
        var button = new Gtk.Button () {
            child = child,
            width_request = 92,
            height_request = 92,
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
