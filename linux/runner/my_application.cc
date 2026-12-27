#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <cstring>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "anilist_credentials.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  gchar** dart_arguments;
  GtkWindow* window;
  FlMethodChannel* credentials_channel;
  FlBinaryMessenger* messenger;
  GQueue* pending_links;
  gboolean rendered;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void open_link(MyApplication* self, const gchar* uri) {
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "location", fl_value_new_string(uri));
  g_autoptr(FlJsonMethodCodec) json = fl_json_method_codec_new();
  FlMethodCodec* codec = FL_METHOD_CODEC(json);
  g_autoptr(GBytes) call = FL_METHOD_CODEC_GET_CLASS(codec)->encode_method_call(
      codec, "pushRouteInformation", args, nullptr);
  if (call) {
    // Keep the engine's existing handler for Dart-to-host navigation updates.
    fl_binary_messenger_send_on_channel(self->messenger, "flutter/navigation",
                                        call, nullptr, nullptr, nullptr);
  }
}

static void first_frame_cb(MyApplication* self, FlView*) {
  self->rendered = TRUE;
  gtk_widget_show(GTK_WIDGET(self->window));
  while (!g_queue_is_empty(self->pending_links)) {
    g_autofree gchar* uri = static_cast<gchar*>(g_queue_pop_head(self->pending_links));
    open_link(self, uri);
  }
}

static void window_destroy_cb(MyApplication* self, GtkWindow*) {
  self->window = nullptr;
  self->rendered = FALSE;
  g_clear_object(&self->credentials_channel);
  g_clear_object(&self->messenger);
  g_queue_clear_full(self->pending_links, g_free);
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->window) {
    if (self->rendered) gtk_window_present(self->window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  g_signal_connect_swapped(window, "destroy", G_CALLBACK(window_destroy_cb),
                           self);

  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    use_header_bar = g_strcmp0(wm_name, "GNOME Shell") == 0;
  }
#endif
  gtk_window_set_title(window, "Shiori");
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Shiori");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  }

  gtk_window_set_icon_name(window, APPLICATION_ID);
  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // Keep the existing Skia path. The new Linux default adds substantial
  // first-frame latency and memory usage on software OpenGL displays.
  fl_dart_project_set_enable_impeller(project, FALSE);
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_arguments);
  g_clear_pointer(&self->dart_arguments, g_strfreev);

  FlView* view = fl_view_new(project);
  GdkRGBA background;
  gdk_rgba_parse(&background, "#000000");
  fl_view_set_background_color(view, &background);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  self->credentials_channel = create_anilist_credentials_channel(messenger);
  self->messenger = FL_BINARY_MESSENGER(g_object_ref(messenger));

  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb), self);
  gtk_widget_realize(GTK_WIDGET(view));
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static int my_application_command_line(GApplication* application,
                                       GApplicationCommandLine* command_line) {
  MyApplication* self = MY_APPLICATION(application);
  g_auto(GStrv) args = g_application_command_line_get_arguments(command_line, nullptr);
  if (!self->window) {
    self->dart_arguments = g_strdupv(args + 1);
    g_application_activate(application);
    return 0;
  }

  for (gchar** arg = args + 1; *arg; ++arg) {
    constexpr gchar kUriPrefix[] = "shiori://anilist/";
    constexpr gchar kBangumi[] = "shiori://bangumi/";
    if ((g_ascii_strncasecmp(*arg, kUriPrefix, sizeof(kUriPrefix) - 1) != 0 &&
         g_ascii_strncasecmp(*arg, kBangumi, sizeof(kBangumi) - 1) != 0) ||
        std::strlen(*arg) > 2048 ||
        !g_utf8_validate(*arg, -1, nullptr)) {
      continue;
    }
    if (self->rendered) {
      open_link(self, *arg);
    } else if (g_queue_get_length(self->pending_links) < 16) {
      g_queue_push_tail(self->pending_links, g_strdup(*arg));
    }
  }
  g_application_activate(application);
  return 0;
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_arguments, g_strfreev);
  g_clear_object(&self->credentials_channel);
  g_clear_object(&self->messenger);
  if (self->pending_links) {
    g_queue_free_full(self->pending_links, g_free);
    self->pending_links = nullptr;
  }
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->pending_links = g_queue_new();
}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("Shiori");
  gdk_set_program_class(APPLICATION_ID);
  return MY_APPLICATION(g_object_new(my_application_get_type(), "application-id",
                                     APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE,
                                     nullptr));
}
