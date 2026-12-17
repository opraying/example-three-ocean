///|
extern "js" fn dom_el_as_three_js(el : @JsRuntime.Any) -> @core.JsValue =
  #|(el) => el

///|
fn parse_nonneg_double(text : String) -> Double? {
  if text.is_empty() {
    return None
  }
  let mut whole = 0.0
  let mut frac = 0.0
  let mut scale = 1.0
  let mut seen_dot = false
  let mut seen_digit = false
  for ch in text {
    if ch == '.' && !seen_dot {
      seen_dot = true
    } else {
      let d = ch.to_int() - '0'.to_int()
      if d < 0 || d > 9 {
        return None
      }
      seen_digit = true
      if seen_dot {
        scale = scale * 10.0
        frac = frac + d.to_double() / scale
      } else {
        whole = whole * 10.0 + d.to_double()
      }
    }
  }
  if seen_digit {
    Some(whole + frac)
  } else {
    None
  }
}

///|
fn parse_query_seconds(search : String) -> Double {
  let raw = match search.strip_prefix("?") {
    Some(s) => s.to_owned()
    None => search
  }
  if raw.is_empty() {
    return 0.0
  }
  for part_view in raw.split("&") {
    let part = part_view.to_owned()
    match part.find("=") {
      Some(eq_idx) => {
        let k = part[0:eq_idx].to_owned()
        let v = part[eq_idx + 1:].to_owned()
        if k == "seconds" {
          match parse_nonneg_double(v) {
            Some(s) => return s
            None => ()
          }
        }
      }
      None => ()
    }
  }
  0.0
}

///|
fn resolve_container(doc : @Dom.Document) -> @Dom.Element {
  try {
    match doc.query_selector("#app") {
      Some(el) => return el
      None => ()
    }
    match doc.query_selector("#root") {
      Some(el) => return el
      None => ()
    }
  } catch {
    _ => ()
  }
  match doc.body() {
    Some(any_body) =>
      match @Dom.Element::cast(any_body) {
        Some(el) => return el
        None => ()
      }
    None => ()
  }
  match doc.document_element() {
    Some(el) => el
    None =>
      doc.create_element("div") catch {
        _ => abort("OceanWeb: cannot resolve DOM container")
      }
  }
}

///|
fn ev_dims(ev : @UiGpu.GpuSurfaceEvent) -> (Double, Double, Double) {
  let scale = if ev.scale > 0.0 { ev.scale } else { 1.0 }
  let w = if ev.width > 0.0 {
    ev.width
  } else {
    ev.pixel_width.to_double() / scale
  }
  let h = if ev.height > 0.0 {
    ev.height
  } else {
    ev.pixel_height.to_double() / scale
  }
  (w.max(1.0), h.max(1.0), scale)
}

///|
/// Browser HostDom entry point for `example-three-ocean`: mounts `@OceanUi.ocean_ui()`
/// in CSS-Native `AppShell` mode with live `@Tailwind.TailwindSheet` CSS compilation,
/// `HostDom::register_gpu_view` canvas lifecycle + Three.js WebGPU, and `start_frame_loop`.
fn main {
  let doc = @Window.document() catch {
    err => abort("OceanWeb: document unavailable: \{err}")
  }
  let container = resolve_container(doc)
  let search = @Window.location().search() catch { _ => "" }
  let max_seconds = parse_query_seconds(search)

  let controller = @OceanUi.OceanController::new()
  let props = @OceanUi.OceanUiProps::new(controller)
  let gpu_gen : Ref[Int32] = { val: 0, }
  let surface_destroyed : Ref[Bool] = { val: false, }
  let latest_ev : Ref[@UiGpu.GpuSurfaceEvent?] = { val: None, }
  let active_engine : Ref[@OceanCore.OceanEngine?] = { val: None, }
  let pending_status : Ref[String?] = { val: None, }
  let root_ref : Ref[
    @UiNativeReconciler.MountedNativeRoot[
      Int32,
      @OceanUi.OceanModel,
      @OceanUi.OceanMsg,
    ]?,
  ] = { val: None, }

  let publish_status = fn(text : String) {
    match root_ref.val {
      Some(root) => root.send(SetStatus(text))
      None => pending_status.val = Some(text)
    }
  }

  let (surface, root) = @UiNativeDom.mount_css_native(
    doc,
    container,
    @OceanUi.ocean_ui(),
    props,
    viewport_mode=@UiHostCore.WebViewportMode::AppShell,
    setup_session=fn(surface, sess) {
      surface.set_dark_mode(true)
      @HostDom.register_gpu_view(
        surface,
        sess,
        on_gpu_ready=fn(ev) {
          gpu_gen.val += 1
          surface_destroyed.val = false
          latest_ev.val = Some(ev)
          let req_gen = gpu_gen.val
          match active_engine.val {
            Some(prev) => {
              prev.dispose()
              controller.detach()
              active_engine.val = None
            }
            None => ()
          }
          let canvas_el = match ev.surface {
            DomCanvas(key) =>
              match @HostDom.dom_canvas_element(key) {
                Some(el) => el
                None => {
                  publish_status("DOM canvas \{key} missing")
                  return
                }
              }
            _ => {
              publish_status("Expected DOM canvas surface")
              return
            }
          }
          let (w, h, scale) = ev_dims(ev)
          let eng_ref : Ref[@OceanCore.OceanEngine?] = { val: None, }
          let engine = @OceanCore.OceanEngine::new_web(
            dom_el_as_three_js(canvas_el.as_any()),
            w,
            h,
            scale,
            on_ready=fn(res) {
              if surface_destroyed.val || gpu_gen.val != req_gen {
                match eng_ref.val {
                  Some(e) => e.dispose()
                  None => ()
                }
                return
              }
              match latest_ev.val {
                Some(latest) =>
                  if latest.pixel_width != ev.pixel_width ||
                    latest.pixel_height != ev.pixel_height ||
                    latest.scale != ev.scale {
                    let (lw, lh, lscale) = ev_dims(latest)
                    match eng_ref.val {
                      Some(e) => e.resize(lw, lh, lscale)
                      None => ()
                    }
                  }
                None => ()
              }
              match res {
                Ok(label) => publish_status(label)
                Err(msg) => publish_status("Error: \{msg}")
              }
            },
          )
          eng_ref.val = Some(engine)
          active_engine.val = Some(engine)
          controller.attach(engine)
        },
        on_gpu_resize=fn(ev) {
          latest_ev.val = Some(ev)
          match active_engine.val {
            Some(engine) => {
              let (w, h, scale) = ev_dims(ev)
              engine.resize(w, h, scale)
            }
            None => ()
          }
        },
        on_surface_destroy=fn(_id, _handle) {
          gpu_gen.val += 1
          surface_destroyed.val = true
          match active_engine.val {
            Some(engine) => {
              engine.dispose()
              controller.detach()
              active_engine.val = None
            }
            None => ()
          }
        },
      )
    },
  )
  root_ref.val = Some(root)
  match pending_status.val {
    Some(s) => {
      pending_status.val = None
      root.send(SetStatus(s))
    }
    None => ()
  }

  let sheet = @Tailwind.TailwindSheet::new()
  let syncing : Ref[Bool] = { val: false, }
  let sync_tw = fn() {
    if syncing.val {
      return
    }
    syncing.val = true
    sheet.clear()
    for cls in root.class_lists() {
      sheet.add_classes(cls)
    }
    surface.apply_css_stylesheet(sheet.to_css())
    syncing.val = false
  }
  sync_tw()
  ignore(root.session().add_after_flush_hook(sync_tw))

  let stop_loop : Ref[(() -> Unit)?] = { val: None, }
  let started : Ref[Double] = { val: 0.0, }
  let last : Ref[Double] = { val: 0.0, }
  let stopped : Ref[Bool] = { val: false, }
  stop_loop.val = Some(
    surface.start_frame_loop(fn(ts_ms) {
      if stopped.val {
        return
      }
      if started.val == 0.0 {
        started.val = ts_ms
        last.val = ts_ms
      }
      let dt = ((ts_ms - last.val) / 1000.0).min(0.25).max(0.0)
      last.val = ts_ms
      match active_engine.val {
        Some(engine) => ignore(engine.tick(dt))
        None => ()
      }
      if max_seconds > 0.0 && (ts_ms - started.val) / 1000.0 >= max_seconds {
        stopped.val = true
        let frames = match active_engine.val {
          Some(engine) => engine.frame_count()
          None => 0
        }
        println("OceanWeb: \{frames} frames rendered")
        match stop_loop.val {
          Some(stop) => stop()
          None => ()
        }
      }
    }),
  )
}
