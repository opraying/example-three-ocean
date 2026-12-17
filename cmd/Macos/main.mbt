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
fn parse_signed_double(text : String) -> Double? {
  match text.strip_prefix("-") {
    Some(rest) =>
      match parse_nonneg_double(rest.to_owned()) {
        Some(v) => Some(-v)
        None => None
      }
    None => parse_nonneg_double(text)
  }
}

///|
fn parse_args() -> (Double, Double?) {
  let mut seconds = 0.0
  let mut elevation : Double? = None
  let args = @env.args()
  let mut i = 1
  while i < args.length() {
    if args[i] == "--seconds" && i + 1 < args.length() {
      i += 1
      seconds = parse_nonneg_double(args[i]).unwrap_or(seconds)
    } else if args[i] == "--elevation" && i + 1 < args.length() {
      i += 1
      elevation = parse_signed_double(args[i])
    }
    i += 1
  }
  (seconds, elevation)
}

///|
fn wake_app() -> Unit {
  let app = @AppKit.ns_app()
  match
    @AppKit.NSEvent::other_event_with_type(
      @AppKit.NSEventTypeApplicationDefined,
      location=@CoreFoundation.CGPoint::new(0.0, 0.0),
      modifier_flags=@Objc2Runtime.Bitflags::new(0L),
      timestamp=0.0,
      window_number=0L,
      context=None,
      subtype=0,
      data1=0L,
      data2=0L,
    ) {
    Some(event) => app.post_event(event, at_start=true)
    None => ()
  }
}

///|
fn stop_app() -> Unit {
  @AppKit.ns_app().stop()
  wake_app()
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
/// Native macOS AppKit shell for `example-three-ocean`: mounts `@OceanUi.ocean_ui()`
/// on a metal-backed `WebGpuCanvasHub` surface using the exact same shared
/// `OceanCore` + `OceanUi` packages as Web.
fn main {
  let (max_seconds, initial_elev_opt) = parse_args()
  let app = @AppKit.ns_app()
  ignore(
    app.set_activation_policy(@AppKit.NSApplicationActivationPolicy::regular()),
  )
  @UiAppKit.set_app_appearance(app, Some(true))

  let style = @AppKit.NSWindowStyleMask::titled() |
    @AppKit.NSWindowStyleMask::closable() |
    @AppKit.NSWindowStyleMask::miniaturizable() |
    @AppKit.NSWindowStyleMask::resizable()
  let win = @AppKit.NSWindow::buffered_rect(
    @CoreFoundation.CGRect::new(120.0, 120.0, 1080.0, 720.0),
    style,
  )
  win.set_title("Golden Hour Ocean")
  win.set_content_min_size(@CoreFoundation.CGSize::new(640.0, 420.0))

  let gpu_hub = @HostWebGPU.WebGpuCanvasHub::new()
  let controller = @OceanUi.OceanController::new()
  let props = match initial_elev_opt {
    Some(elev) =>
      @OceanUi.OceanUiProps::new(
        controller,
        initial_elevation=elev,
        initial_cycle=false,
      )
    None => @OceanUi.OceanUiProps::new(controller)
  }

  let gpu_gen : Ref[Int32] = { val: 0, }
  let surface_destroyed : Ref[Bool] = { val: false, }
  let latest_ev : Ref[@UiGpu.GpuSurfaceEvent?] = { val: None, }
  let active_handle : Ref[@HostWebGPU.EngineSurfaceHandle?] = { val: None, }
  let active_engine : Ref[@OceanCore.OceanEngine?] = { val: None, }
  let gpu_registry : Ref[@HostAppKit.AppKitGpuRegistry?] = { val: None, }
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

  let release_gpu = fn() {
    match active_engine.val {
      Some(engine) => {
        engine.dispose()
        controller.detach()
        active_engine.val = None
      }
      None => ()
    }
    match active_handle.val {
      Some(handle) => {
        handle.release()
        active_handle.val = None
      }
      None => ()
    }
  }

  let (surface, root) = @UiAppKit.mount_window(
    win,
    @OceanUi.ocean_ui(),
    props,
    setup_session=fn(surface, sess) {
      surface.set_appearance(Some(true))
      gpu_registry.val = Some(
        @HostAppKit.register_gpu_view(
          surface,
          sess,
          on_gpu_ready=fn(ev) {
            gpu_gen.val += 1
            surface_destroyed.val = false
            latest_ev.val = Some(ev)
            let req_gen = gpu_gen.val
            release_gpu()
            match
              gpu_hub.acquire_engine_surface(
                ev.host_node_id,
                ev.surface,
                ev.pixel_width,
                ev.pixel_height,
              ) {
              Err(err) => publish_status("GPU error: \{err}")
              Ok(handle) => {
                let (w, h, scale) = ev_dims(ev)
                let eng_ref : Ref[@OceanCore.OceanEngine?] = { val: None, }
                let engine = @OceanCore.OceanEngine::new_native(
                  handle.device(),
                  handle.canvas_context(),
                  w,
                  h,
                  scale,
                  on_ready=fn(res) {
                    if surface_destroyed.val || gpu_gen.val != req_gen {
                      match eng_ref.val {
                        Some(e) => e.dispose()
                        None => ()
                      }
                      handle.release()
                      return
                    }
                    match res {
                      Ok(label) => publish_status(label)
                      Err(msg) => publish_status("Init error: \{msg}")
                    }
                  },
                )
                match initial_elev_opt {
                  Some(elev) => engine.set_sun(elev, 180.0)
                  None => ()
                }
                eng_ref.val = Some(engine)
                active_handle.val = Some(handle)
                active_engine.val = Some(engine)
                controller.attach(engine)
              }
            }
          },
          on_gpu_resize=fn(ev) {
            latest_ev.val = Some(ev)
            match (active_handle.val, active_engine.val) {
              (Some(handle), Some(engine)) => {
                ignore(handle.resize(ev.pixel_width, ev.pixel_height))
                let (w, h, scale) = ev_dims(ev)
                engine.resize(w, h, scale)
              }
              _ => ()
            }
          },
          on_surface_destroy=fn(_id, _handle) {
            gpu_gen.val += 1
            surface_destroyed.val = true
            release_gpu()
          },
        ),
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

  let menu_subs = @UiAppKit.setup_standard_menus(
    app,
    app_name="Golden Hour Ocean",
    on_quit=Some(fn() { stop_app() }),
  )
  let decl = @Objc2Runtime.ClassDecl::anonymous()
    |> @AppKit.NSWindowDelegate::on_window_will_close(fn(_me, _note) {
      stop_app()
    })
    |> @AppKit.NSApplicationDelegate::on_application_did_finish_launching(fn(
      _me,
      _note,
    ) {
      @AppKit.ns_app().activate_ignoring_other_apps(true)
    })
  let (delegate_obj, delegate_raw) = match decl.instance() {
    Some(obj) => (@Foundation.NSObject::from_object(obj), obj)
    None => abort("OceanMacos: failed to create AppKit delegate")
  }
  win.set_delegate(Some(@AppKit.NSWindowDelegate::from_object(delegate_raw)))
  app.set_delegate(
    Some(@AppKit.NSApplicationDelegate::from_object(delegate_raw)),
  )

  win.make_key_and_order_front()
  let started : Ref[Double] = { val: 0.0, }
  let last : Ref[Double] = { val: 0.0, }
  let stopped : Ref[Bool] = { val: false, }
  let stop_loop = surface.start_frame_loop(fn(ts_ms) {
    if stopped.val {
      return
    }
    if started.val == 0.0 {
      started.val = ts_ms
      last.val = ts_ms
    }
    let dt = ((ts_ms - last.val) / 1000.0).min(0.25).max(0.0)
    last.val = ts_ms
    match (active_engine.val, active_handle.val) {
      (Some(engine), Some(handle)) =>
        if engine.tick(dt) {
          ignore(handle.present())
        }
      _ => ()
    }
    if max_seconds > 0.0 && (ts_ms - started.val) / 1000.0 >= max_seconds {
      stopped.val = true
      let frames = match active_engine.val {
        Some(engine) => engine.frame_count()
        None => 0
      }
      println("OceanMacos: \{frames} frames rendered")
      stop_app()
    }
  })

  app.run()
  stopped.val = true
  stop_loop()
  for sub in menu_subs {
    sub.cancel()
  }
  release_gpu()
  ignore(gpu_registry.val)
  root.dispose()
  surface.close()
  gpu_hub.destroy()
  ignore(delegate_obj)
}
