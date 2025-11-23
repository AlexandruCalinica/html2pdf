#include <glib.h>
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>

typedef struct {
  GMainLoop *loop;
  WebKitWebView *view;
  gchar *out_pdf_path;
  gboolean done;
  gboolean success;
} Ctx;

static void on_print_finished(WebKitPrintOperation *op, gpointer user_data) {
  (void)op; // Silence unused parameter warning
  Ctx *ctx = (Ctx *)user_data;
  g_print("Print operation finished\n");
  ctx->success = TRUE;
  ctx->done = TRUE;
  g_main_loop_quit(ctx->loop);
}

static void on_load_changed(WebKitWebView *view, WebKitLoadEvent load_event,
                            gpointer user_data) {
  if (load_event != WEBKIT_LOAD_FINISHED)
    return;
  
  g_print("Page load finished, starting print operation\n");
  Ctx *ctx = (Ctx *)user_data;

  WebKitPrintOperation *op = webkit_print_operation_new(view);

  GtkPrintSettings *ps = gtk_print_settings_new();
  
  // Ensure we have an absolute path
  gchar *abs_path;
  if (g_path_is_absolute(ctx->out_pdf_path)) {
    abs_path = g_strdup(ctx->out_pdf_path);
  } else {
    gchar *cwd = g_get_current_dir();
    abs_path = g_build_filename(cwd, ctx->out_pdf_path, NULL);
    g_free(cwd);
  }
  
  // Set print to file
  gtk_print_settings_set_printer(ps, "Print to File");
  gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
  gtk_print_settings_set(ps, GTK_PRINT_SETTINGS_OUTPUT_URI, 
                         g_strdup_printf("file://%s", abs_path));
  
  g_print("Printing to: %s\n", abs_path);

  // Set up page
  GtkPageSetup *pg = gtk_page_setup_new();
  gtk_page_setup_set_paper_size(pg, gtk_paper_size_new(GTK_PAPER_NAME_A4));
  gtk_page_setup_set_top_margin(pg, 10.0, GTK_UNIT_MM);
  gtk_page_setup_set_bottom_margin(pg, 10.0, GTK_UNIT_MM);
  gtk_page_setup_set_left_margin(pg, 10.0, GTK_UNIT_MM);
  gtk_page_setup_set_right_margin(pg, 10.0, GTK_UNIT_MM);

  webkit_print_operation_set_print_settings(op, ps);
  webkit_print_operation_set_page_setup(op, pg);

  g_signal_connect(op, "finished", G_CALLBACK(on_print_finished), ctx);
  
  // Start the print operation
  webkit_print_operation_print(op);
  
  g_free(abs_path);
}

int main(int argc, char **argv) {
  g_print("Starting html2pdf...\n");
  gtk_init(&argc, &argv);
  
  if (argc < 3) {
    g_printerr("Usage: %s input.html output.pdf [base_uri]\n", argv[0]);
    return 2;
  }
  
  const char *html_path = argv[1];
  const char *out_pdf = argv[2];
  const char *base_uri = (argc > 3) ? argv[3] : "file:///";

  gchar *html = NULL;
  g_print("Reading HTML file: %s\n", html_path);
  if (!g_file_get_contents(html_path, &html, NULL, NULL)) {
    g_printerr("Failed to read HTML file: %s\n", html_path);
    return 1;
  }

  Ctx ctx = {0};
  ctx.loop = g_main_loop_new(NULL, FALSE);
  ctx.out_pdf_path = g_strdup(out_pdf);
  ctx.success = FALSE;
  ctx.done = FALSE;

  WebKitSettings *settings = webkit_settings_new();
  webkit_settings_set_enable_javascript(settings, TRUE);
  webkit_settings_set_enable_mediasource(settings, FALSE);
  webkit_settings_set_enable_webaudio(settings, FALSE);

  WebKitWebContext *wctx = webkit_web_context_new();
  ctx.view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(wctx));
  webkit_web_view_set_settings(ctx.view, settings);

  g_signal_connect(ctx.view, "load-changed", G_CALLBACK(on_load_changed), &ctx);

  g_print("Loading HTML content...\n");
  webkit_web_view_load_html(ctx.view, html, base_uri);
  
  // Run main loop with timeout
  g_timeout_add_seconds(30, (GSourceFunc)g_main_loop_quit, ctx.loop);
  g_main_loop_run(ctx.loop);
  
  g_print("Main loop finished. Success: %s\n", ctx.success ? "TRUE" : "FALSE");

  g_free(html);
  g_free(ctx.out_pdf_path);
  g_main_loop_unref(ctx.loop);
  
  return ctx.success ? 0 : 1;
}