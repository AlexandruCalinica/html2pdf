#include <glib.h>
#include <gtk/gtk.h>
#include <jsc/jsc.h>
#include <string.h>
#include <webkit2/webkit2.h>

#ifndef HTML2PDF_VERSION
#define HTML2PDF_VERSION "dev"
#endif

typedef enum {
  PHASE_STARTING,
  PHASE_LOADING,
  PHASE_READY_WAIT,
  PHASE_PRINTING,
  PHASE_DONE
} Phase;

typedef struct {
  gchar *input_html;
  gchar *input_url;
  gchar *output;
  gchar *base_uri;
  gchar *page_size;
  gchar *ready_expression;
  gdouble margin_top;
  gdouble margin_right;
  gdouble margin_bottom;
  gdouble margin_left;
  guint timeout_ms;
} Options;

typedef struct {
  GMainLoop *loop;
  WebKitWebView *view;
  Options options;
  Phase phase;
  guint timeout_id;
  gboolean completed;
  gboolean success;
} Ctx;

static void usage(const char *program) {
  g_printerr("Usage: %s --input-html <path>|--input-url <url> --output <path> [options]\n", program);
  g_printerr("       %s input.html output.pdf [base_uri]\n", program);
  g_printerr("\nOptions:\n");
  g_printerr("  --input-html <path>        HTML file to render\n");
  g_printerr("  --input-url <url>          URL to render\n");
  g_printerr("  --output <path>            PDF output path\n");
  g_printerr("  --base-uri <uri>           Base URI for relative assets\n");
  g_printerr("  --page-size <A4|Letter>    Page size, default A4\n");
  g_printerr("  --margin-top <mm>          Top margin, default 10\n");
  g_printerr("  --margin-right <mm>        Right margin, default 10\n");
  g_printerr("  --margin-bottom <mm>       Bottom margin, default 10\n");
  g_printerr("  --margin-left <mm>         Left margin, default 10\n");
  g_printerr("  --timeout-ms <n>           Total timeout, default 30000\n");
  g_printerr("  --ready-expression <js>    Print after Boolean(js) becomes true\n");
  g_printerr("  --version, -V              Print the version and exit\n");
}

static gboolean wants_version(int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    if (g_strcmp0(argv[i], "--version") == 0 || g_strcmp0(argv[i], "-V") == 0) {
      return TRUE;
    }
  }
  return FALSE;
}

static gchar *json_escape(const gchar *value) {
  GString *out = g_string_new("");
  for (const gchar *p = value ? value : ""; *p; p++) {
    switch (*p) {
    case '\\':
      g_string_append(out, "\\\\");
      break;
    case '"':
      g_string_append(out, "\\\"");
      break;
    case '\n':
      g_string_append(out, "\\n");
      break;
    case '\r':
      g_string_append(out, "\\r");
      break;
    case '\t':
      g_string_append(out, "\\t");
      break;
    default:
      g_string_append_c(out, *p);
      break;
    }
  }
  return g_string_free(out, FALSE);
}

static void diagnostic(const gchar *level, const gchar *code, const gchar *message) {
  gchar *escaped = json_escape(message);
  g_printerr("{\"level\":\"%s\",\"code\":\"%s\",\"message\":\"%s\"}\n", level, code, escaped);
  g_free(escaped);
}

static void free_options(Options *options) {
  g_free(options->input_html);
  g_free(options->input_url);
  g_free(options->output);
  g_free(options->base_uri);
  g_free(options->page_size);
  g_free(options->ready_expression);
}

static void init_options(Options *options) {
  memset(options, 0, sizeof(*options));
  options->page_size = g_strdup("A4");
  options->margin_top = 10.0;
  options->margin_right = 10.0;
  options->margin_bottom = 10.0;
  options->margin_left = 10.0;
  options->timeout_ms = 30000;
}

static gboolean parse_double(const gchar *value, gdouble *out) {
  gchar *end = NULL;
  gdouble parsed = g_ascii_strtod(value, &end);
  if (!value || end == value || *end != '\0' || parsed < 0) {
    return FALSE;
  }
  *out = parsed;
  return TRUE;
}

static gboolean parse_uint(const gchar *value, guint *out) {
  gchar *end = NULL;
  guint64 parsed = g_ascii_strtoull(value, &end, 10);
  if (!value || end == value || *end != '\0' || parsed == 0 || parsed > G_MAXUINT) {
    return FALSE;
  }
  *out = (guint)parsed;
  return TRUE;
}

static gchar *default_base_uri_for_html(const gchar *html_path) {
  gchar *absolute = g_canonicalize_filename(html_path, NULL);
  gchar *directory = g_path_get_dirname(absolute);
  gchar *uri = g_filename_to_uri(directory, NULL, NULL);
  g_free(directory);
  g_free(absolute);
  return uri ? uri : g_strdup("file:///");
}

static gboolean parse_options(int argc, char **argv, Options *options) {
  init_options(options);

  gboolean named = FALSE;
  for (int i = 1; i < argc; i++) {
    if (g_str_has_prefix(argv[i], "--")) {
      named = TRUE;
      break;
    }
  }

  if (!named) {
    if (argc < 3) {
      diagnostic("error", "usage", "missing required positional arguments");
      return FALSE;
    }
    options->input_html = g_strdup(argv[1]);
    options->output = g_strdup(argv[2]);
    options->base_uri = (argc > 3) ? g_strdup(argv[3]) : default_base_uri_for_html(argv[1]);
    return TRUE;
  }

  for (int i = 1; i < argc; i++) {
    const gchar *arg = argv[i];
    const gchar *value = NULL;

    if (g_strcmp0(arg, "--help") == 0 || g_strcmp0(arg, "-h") == 0) {
      return FALSE;
    }

    if (i + 1 < argc) {
      value = argv[i + 1];
    }

    if (g_strcmp0(arg, "--input-html") == 0) {
      if (!value) return FALSE;
      g_free(options->input_html);
      options->input_html = g_strdup(value);
      i++;
    } else if (g_strcmp0(arg, "--input-url") == 0) {
      if (!value) return FALSE;
      g_free(options->input_url);
      options->input_url = g_strdup(value);
      i++;
    } else if (g_strcmp0(arg, "--output") == 0) {
      if (!value) return FALSE;
      g_free(options->output);
      options->output = g_strdup(value);
      i++;
    } else if (g_strcmp0(arg, "--base-uri") == 0) {
      if (!value) return FALSE;
      g_free(options->base_uri);
      options->base_uri = g_strdup(value);
      i++;
    } else if (g_strcmp0(arg, "--page-size") == 0) {
      if (!value) return FALSE;
      g_free(options->page_size);
      options->page_size = g_strdup(value);
      i++;
    } else if (g_strcmp0(arg, "--margin-top") == 0) {
      if (!value || !parse_double(value, &options->margin_top)) return FALSE;
      i++;
    } else if (g_strcmp0(arg, "--margin-right") == 0) {
      if (!value || !parse_double(value, &options->margin_right)) return FALSE;
      i++;
    } else if (g_strcmp0(arg, "--margin-bottom") == 0) {
      if (!value || !parse_double(value, &options->margin_bottom)) return FALSE;
      i++;
    } else if (g_strcmp0(arg, "--margin-left") == 0) {
      if (!value || !parse_double(value, &options->margin_left)) return FALSE;
      i++;
    } else if (g_strcmp0(arg, "--timeout-ms") == 0) {
      if (!value || !parse_uint(value, &options->timeout_ms)) return FALSE;
      i++;
    } else if (g_strcmp0(arg, "--ready-expression") == 0) {
      if (!value) return FALSE;
      g_free(options->ready_expression);
      options->ready_expression = g_strdup(value);
      i++;
    } else {
      diagnostic("error", "usage", "unknown option");
      return FALSE;
    }
  }

  if ((options->input_html && options->input_url) || (!options->input_html && !options->input_url)) {
    diagnostic("error", "usage", "provide exactly one of --input-html or --input-url");
    return FALSE;
  }

  if (!options->output) {
    diagnostic("error", "usage", "--output is required");
    return FALSE;
  }

  if (!options->base_uri && options->input_html) {
    options->base_uri = default_base_uri_for_html(options->input_html);
  }

  return TRUE;
}

static gboolean verify_output_pdf(const gchar *path, gchar **message) {
  gchar *contents = NULL;
  gsize length = 0;
  GError *error = NULL;

  if (!g_file_get_contents(path, &contents, &length, &error)) {
    *message = g_strdup_printf("output file missing or unreadable: %s", error ? error->message : path);
    g_clear_error(&error);
    return FALSE;
  }

  if (length < 4) {
    *message = g_strdup("output file is empty or too small");
    g_free(contents);
    return FALSE;
  }

  if (memcmp(contents, "%PDF", 4) != 0) {
    *message = g_strdup("output file does not start with %PDF");
    g_free(contents);
    return FALSE;
  }

  g_free(contents);
  return TRUE;
}

static void finish(Ctx *ctx, gboolean success, const gchar *code, const gchar *message) {
  if (ctx->completed) {
    return;
  }

  ctx->completed = TRUE;
  ctx->success = success;
  ctx->phase = PHASE_DONE;

  if (ctx->timeout_id) {
    g_source_remove(ctx->timeout_id);
    ctx->timeout_id = 0;
  }

  if (!success) {
    diagnostic("error", code, message);
  }

  g_main_loop_quit(ctx->loop);
}

static gboolean on_timeout(gpointer user_data) {
  Ctx *ctx = (Ctx *)user_data;
  const gchar *code = "timeout";

  if (ctx->phase == PHASE_LOADING) {
    code = "load_timeout";
  } else if (ctx->phase == PHASE_READY_WAIT) {
    code = "ready_timeout";
  } else if (ctx->phase == PHASE_PRINTING) {
    code = "print_timeout";
  }

  finish(ctx, FALSE, code, "conversion timed out");
  return G_SOURCE_REMOVE;
}

static GtkPaperSize *paper_size_from_name(const gchar *name) {
  if (g_ascii_strcasecmp(name, "Letter") == 0) {
    return gtk_paper_size_new(GTK_PAPER_NAME_LETTER);
  }
  return gtk_paper_size_new(GTK_PAPER_NAME_A4);
}

static void on_print_finished(WebKitPrintOperation *operation, gpointer user_data) {
  (void)operation;
  Ctx *ctx = (Ctx *)user_data;
  gchar *message = NULL;

  if (!verify_output_pdf(ctx->options.output, &message)) {
    finish(ctx, FALSE, "output_invalid", message);
    g_free(message);
    return;
  }

  finish(ctx, TRUE, NULL, NULL);
}

static void on_print_failed(WebKitPrintOperation *operation, GError *error, gpointer user_data) {
  (void)operation;
  Ctx *ctx = (Ctx *)user_data;
  finish(ctx, FALSE, "print_failed", error ? error->message : "print operation failed");
}

static void start_print(Ctx *ctx) {
  if (ctx->completed) {
    return;
  }

  ctx->phase = PHASE_PRINTING;
  WebKitPrintOperation *op = webkit_print_operation_new(ctx->view);
  GtkPrintSettings *ps = gtk_print_settings_new();
  GtkPageSetup *pg = gtk_page_setup_new();
  GtkPaperSize *paper = paper_size_from_name(ctx->options.page_size);

  gchar *cwd = g_get_current_dir();
  gchar *abs_path = g_path_is_absolute(ctx->options.output)
                        ? g_strdup(ctx->options.output)
                        : g_build_filename(cwd, ctx->options.output, NULL);
  gchar *output_uri = g_filename_to_uri(abs_path, NULL, NULL);
  if (!output_uri) {
    output_uri = g_strdup_printf("file://%s", abs_path);
  }

  gtk_print_settings_set_printer(ps, "Print to File");
  gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
  gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_URI, output_uri);

  gtk_page_setup_set_paper_size(pg, paper);
  gtk_page_setup_set_top_margin(pg, ctx->options.margin_top, GTK_UNIT_MM);
  gtk_page_setup_set_right_margin(pg, ctx->options.margin_right, GTK_UNIT_MM);
  gtk_page_setup_set_bottom_margin(pg, ctx->options.margin_bottom, GTK_UNIT_MM);
  gtk_page_setup_set_left_margin(pg, ctx->options.margin_left, GTK_UNIT_MM);

  webkit_print_operation_set_print_settings(op, ps);
  webkit_print_operation_set_page_setup(op, pg);

  g_signal_connect(op, "finished", G_CALLBACK(on_print_finished), ctx);
  g_signal_connect(op, "failed", G_CALLBACK(on_print_failed), ctx);

  webkit_print_operation_print(op);

  gtk_paper_size_free(paper);
  g_object_unref(pg);
  g_object_unref(ps);
  g_free(output_uri);
  g_free(abs_path);
  g_free(cwd);
}

static gboolean schedule_ready_poll(gpointer user_data);

static void on_ready_evaluated(GObject *source_object, GAsyncResult *result, gpointer user_data) {
  Ctx *ctx = (Ctx *)user_data;
  if (ctx->completed) {
    return;
  }

  GError *error = NULL;
  JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(source_object), result, &error);
  if (error) {
    finish(ctx, FALSE, "ready_failed", error->message);
    g_clear_error(&error);
    return;
  }

  gboolean ready = value && jsc_value_is_boolean(value) && jsc_value_to_boolean(value);
  if (value) {
    g_object_unref(value);
  }

  if (ready) {
    start_print(ctx);
  } else {
    g_timeout_add(100, schedule_ready_poll, ctx);
  }
}

static gboolean schedule_ready_poll(gpointer user_data) {
  Ctx *ctx = (Ctx *)user_data;
  if (ctx->completed) {
    return G_SOURCE_REMOVE;
  }

  gchar *script = g_strdup_printf("Boolean(%s)", ctx->options.ready_expression);
  webkit_web_view_evaluate_javascript(ctx->view, script, -1, NULL, NULL, NULL, on_ready_evaluated, ctx);
  g_free(script);
  return G_SOURCE_REMOVE;
}

static void after_load_finished(Ctx *ctx) {
  if (ctx->options.ready_expression) {
    ctx->phase = PHASE_READY_WAIT;
    schedule_ready_poll(ctx);
  } else {
    start_print(ctx);
  }
}

static void on_load_changed(WebKitWebView *view, WebKitLoadEvent load_event, gpointer user_data) {
  (void)view;
  if (load_event != WEBKIT_LOAD_FINISHED) {
    return;
  }
  after_load_finished((Ctx *)user_data);
}

static gboolean on_load_failed(WebKitWebView *view, WebKitLoadEvent load_event, gchar *failing_uri,
                               GError *error, gpointer user_data) {
  (void)view;
  (void)load_event;
  (void)failing_uri;
  finish((Ctx *)user_data, FALSE, "load_failed", error ? error->message : "load failed");
  return TRUE;
}

static gboolean on_tls_failed(WebKitWebView *view, gchar *failing_uri, GTlsCertificate *certificate,
                              GTlsCertificateFlags errors, gpointer user_data) {
  (void)view;
  (void)failing_uri;
  (void)certificate;
  (void)errors;
  finish((Ctx *)user_data, FALSE, "tls_failed", "TLS validation failed");
  return TRUE;
}

static void on_web_process_terminated(WebKitWebView *view, WebKitWebProcessTerminationReason reason,
                                      gpointer user_data) {
  (void)view;
  (void)reason;
  finish((Ctx *)user_data, FALSE, "web_process_terminated", "WebKit web process terminated");
}

int main(int argc, char **argv) {
  Ctx ctx = {0};

  if (wants_version(argc, argv)) {
    g_print("html2pdf %s\n", HTML2PDF_VERSION);
    return 0;
  }

  if (!parse_options(argc, argv, &ctx.options)) {
    usage(argv[0]);
    free_options(&ctx.options);
    return 2;
  }

  gtk_init(&argc, &argv);

  ctx.loop = g_main_loop_new(NULL, FALSE);
  ctx.phase = PHASE_STARTING;
  ctx.timeout_id = g_timeout_add(ctx.options.timeout_ms, on_timeout, &ctx);

  WebKitSettings *settings = webkit_settings_new();
  webkit_settings_set_enable_javascript(settings, TRUE);
  webkit_settings_set_enable_mediasource(settings, FALSE);
  webkit_settings_set_enable_webaudio(settings, FALSE);

  WebKitWebContext *wctx = webkit_web_context_new();
  ctx.view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(wctx));
  webkit_web_view_set_settings(ctx.view, settings);

  g_signal_connect(ctx.view, "load-changed", G_CALLBACK(on_load_changed), &ctx);
  g_signal_connect(ctx.view, "load-failed", G_CALLBACK(on_load_failed), &ctx);
  g_signal_connect(ctx.view, "load-failed-with-tls-errors", G_CALLBACK(on_tls_failed), &ctx);
  g_signal_connect(ctx.view, "web-process-terminated", G_CALLBACK(on_web_process_terminated), &ctx);

  ctx.phase = PHASE_LOADING;
  if (ctx.options.input_url) {
    webkit_web_view_load_uri(ctx.view, ctx.options.input_url);
  } else {
    gchar *html = NULL;
    GError *error = NULL;
    if (!g_file_get_contents(ctx.options.input_html, &html, NULL, &error)) {
      diagnostic("error", "input_read_failed", error ? error->message : "failed to read HTML file");
      g_clear_error(&error);
      if (ctx.timeout_id) {
        g_source_remove(ctx.timeout_id);
      }
      free_options(&ctx.options);
      g_main_loop_unref(ctx.loop);
      g_object_unref(settings);
      g_object_unref(wctx);
      return 1;
    }
    webkit_web_view_load_html(ctx.view, html, ctx.options.base_uri ? ctx.options.base_uri : "file:///");
    g_free(html);
  }

  g_main_loop_run(ctx.loop);

  free_options(&ctx.options);
  g_main_loop_unref(ctx.loop);
  g_object_unref(settings);
  g_object_unref(wctx);

  return ctx.success ? 0 : 1;
}
