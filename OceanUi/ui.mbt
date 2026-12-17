///|
/// Platform-neutral controller handle shared between `OceanUi` TEA updates and
/// the host surface loop (`Web` DOM or `macOS` AppKit).
pub struct OceanController {
  priv engine : Ref[@OceanCore.OceanEngine?]
}

///|
pub fn OceanController::new() -> OceanController {
  { engine: { val: None, }, }
}

///|
pub fn OceanController::attach(
  self : OceanController,
  engine : @OceanCore.OceanEngine,
) -> Unit {
  self.engine.val = Some(engine)
}

///|
pub fn OceanController::detach(self : OceanController) -> Unit {
  self.engine.val = None
}

///|
pub fn OceanController::engine(
  self : OceanController,
) -> @OceanCore.OceanEngine? {
  self.engine.val
}

///|
pub fn OceanController::set_sun(
  self : OceanController,
  elevation : Double,
  azimuth : Double,
) -> Unit {
  match self.engine.val {
    Some(e) => e.set_sun(elevation, azimuth)
    None => ()
  }
}

///|
pub fn OceanController::set_cycle(self : OceanController, on : Bool) -> Unit {
  match self.engine.val {
    Some(e) => e.set_cycle(on)
    None => ()
  }
}

///|
pub fn OceanController::set_exposure(
  self : OceanController,
  exposure : Double,
) -> Unit {
  match self.engine.val {
    Some(e) => e.set_exposure(exposure)
    None => ()
  }
}

///|
pub fn OceanController::set_clouds(
  self : OceanController,
  coverage : Double,
) -> Unit {
  match self.engine.val {
    Some(e) => e.set_clouds(coverage)
    None => ()
  }
}

///|
pub fn OceanController::reset_camera(self : OceanController) -> Unit {
  match self.engine.val {
    Some(e) => e.reset_camera()
    None => ()
  }
}

///|
pub fn OceanController::on_input(
  self : OceanController,
  ev : @UiHostCore.InputEvent,
) -> Unit {
  match self.engine.val {
    Some(e) => e.on_input(ev)
    None => ()
  }
}

///|
pub(all) struct OceanUiProps {
  controller : OceanController
  initial_elevation : Double
  initial_azimuth : Double
  initial_cycle : Bool
  initial_exposure : Double
  initial_clouds : Double
}

///|
pub fn OceanUiProps::new(
  controller : OceanController,
  initial_elevation~ : Double = 4.0,
  initial_azimuth~ : Double = 180.0,
  initial_cycle~ : Bool = true,
  initial_exposure~ : Double = 0.35,
  initial_clouds~ : Double = 0.4,
) -> OceanUiProps {
  {
    controller,
    initial_elevation,
    initial_azimuth,
    initial_cycle,
    initial_exposure,
    initial_clouds,
  }
}

///|
pub(all) struct OceanModel {
  cycle : Bool
  elevation : Double
  azimuth : Double
  exposure : Double
  clouds : Double
  panel_open : Bool
  status : String
}

///|
pub(all) enum OceanMsg {
  SetCycle(Bool)
  SetElevation(Double)
  SetAzimuth(Double)
  SetExposure(Double)
  SetClouds(Double)
  TogglePanel
  ResetCamera
  Input(@UiHostCore.InputEvent)
  SetStatus(String)
}

///|
fn fmt_1dp(v : Double) -> String {
  let scaled = (v * 10.0).round()
  let neg = scaled < 0.0
  let abs_v = scaled.abs().to_int()
  let whole = abs_v / 10
  let frac = abs_v % 10
  let sign = if neg && abs_v > 0 { "-" } else { "" }
  "\{sign}\{whole}.\{frac}"
}

///|
fn fmt_2dp(v : Double) -> String {
  let scaled = (v * 100.0).round()
  let neg = scaled < 0.0
  let abs_v = scaled.abs().to_int()
  let whole = abs_v / 100
  let frac = abs_v % 100
  let pad = if frac < 10 { "0" } else { "" }
  let sign = if neg && abs_v > 0 { "-" } else { "" }
  "\{sign}\{whole}.\{pad}\{frac}"
}

///|
fn slider_row(
  title : String,
  readout : String,
  value : Double,
  min : Double,
  max : Double,
  step : Double,
  testid : String,
  on_change : (Double) -> OceanMsg,
) -> @Ui.ViewNode[OceanMsg, @Ui.NoEnv] {
  @UiNative.vstack(spacing=4.0, fill_cross=true, class="w-full gap-1", [
    @UiNative.hstack(
      justify=SpaceBetween,
      align=Center,
      class="w-full items-center justify-between",
      [
        @UiNative.label(
          title,
          role=Caption,
          color=Secondary,
          class="text-xs text-white/80",
        ),
        @UiNative.label(
          readout,
          role=Mono,
          color=Primary,
          class="text-xs font-mono text-white/95 tabular-nums",
        ),
      ],
    ),
    @UiNative.slider(
      value~,
      on_change~,
      min~,
      max~,
      step~,
      grow=true,
      class="w-full",
      testid~,
    ),
  ])
}

///|
/// Shared declarative `UiNative` root for `example-three-ocean` (`native+js`,
/// zero OS FFI).
pub fn ocean_ui() -> @Ui.UiComp[OceanUiProps, OceanModel, OceanMsg, @Ui.NoEnv] {
  @Ui.UiComp::make(
    "OceanUi",
    init=fn(ctx) {
      let p = ctx.props()
      ctx.set({
        cycle: p.initial_cycle,
        elevation: p.initial_elevation,
        azimuth: p.initial_azimuth,
        exposure: p.initial_exposure,
        clouds: p.initial_clouds,
        panel_open: true,
        status: "Initializing WebGPU...",
      })
    },
    update=fn(ctx, msg) {
      let p = ctx.props()
      let m = ctx.model()
      match msg {
        SetCycle(on) => {
          p.controller.set_cycle(on)
          ctx.set({ ..m, cycle: on, })
        }
        SetElevation(elev) => {
          p.controller.set_sun(elev, m.azimuth)
          ctx.set({ ..m, elevation: elev, cycle: false, })
        }
        SetAzimuth(az) => {
          p.controller.set_sun(m.elevation, az)
          ctx.set({ ..m, azimuth: az, cycle: false, })
        }
        SetExposure(exposure) => {
          p.controller.set_exposure(exposure)
          ctx.set({ ..m, exposure, })
        }
        SetClouds(clouds) => {
          p.controller.set_clouds(clouds)
          ctx.set({ ..m, clouds, })
        }
        TogglePanel => ctx.set({ ..m, panel_open: !m.panel_open, })
        ResetCamera => {
          p.controller.reset_camera()
          ctx.set(m)
        }
        Input(ie) => {
          p.controller.on_input(ie)
          ctx.set(m)
        }
        SetStatus(status) => ctx.set({ ..m, status, })
      }
    },
    view=fn(_ctx, m) {
      let toggle_label = if m.panel_open { "Collapse" } else { "Settings" }
      let title_card = @UiNative.vstack(
        spacing=6.0,
        padding=@UiHostCore.Insets::all(12.0),
        max_width=320.0,
        surface=Card,
        corner_radius=12.0,
        border=true,
        testid="ocean-title-card",
        class="pointer-events-auto rounded-xl bg-black/55 border border-white/15 p-3 backdrop-blur-md text-white max-w-xs gap-1.5",
        [
          @UiNative.label(
            "Golden Hour Ocean",
            role=Title,
            weight=Semibold,
            color=Primary,
            class="text-base font-semibold text-white",
          ),
          @UiNative.label(
            "SkyMesh scattering, reflective WaterMesh normals, chrome knot and PMREM sky baking.",
            role=Caption,
            color=Secondary,
            class="text-xs text-white/75 leading-snug",
          ),
          @UiNative.label(
            m.status,
            role=Mono,
            color=Accent,
            testid="ocean-status",
            class="text-xs font-mono text-sky-300",
          ),
        ],
      )
      let panel_children : Array[@Ui.ViewNode[OceanMsg, @Ui.NoEnv]] = [
        @UiNative.hstack(
          justify=SpaceBetween,
          align=Center,
          class="w-full items-center justify-between gap-2",
          [
            @UiNative.label(
              "Controls",
              role=SectionHeader,
              weight=Semibold,
              color=Primary,
              class="text-xs font-semibold uppercase tracking-wide text-white/90",
            ),
            @UiNative.button(
              toggle_label,
              on_press=TogglePanel,
              variant="ghost",
              testid="btn-toggle-panel",
              class="text-xs px-2 py-1 rounded-md bg-white/10 hover:bg-white/20 text-white",
            ),
          ],
        ),
      ]
      if m.panel_open {
        panel_children.push(
          @UiNative.checkbox(
            "Watch sunset",
            checked=m.cycle,
            on_change=fn(b) { SetCycle(b) },
            color=Primary,
            testid="toggle-cycle",
            class="text-xs text-white",
          ),
        )
        panel_children.push(
          slider_row(
            "Sun height",
            fmt_1dp(m.elevation) + " deg",
            m.elevation,
            -2.0,
            40.0,
            0.1,
            "slider-elevation",
            fn(v) { SetElevation(v) },
          ),
        )
        panel_children.push(
          slider_row(
            "Sun direction",
            fmt_1dp(m.azimuth) + " deg",
            m.azimuth,
            -180.0,
            180.0,
            0.5,
            "slider-azimuth",
            fn(v) { SetAzimuth(v) },
          ),
        )
        panel_children.push(
          slider_row(
            "Brightness",
            fmt_2dp(m.exposure),
            m.exposure,
            0.02,
            0.60,
            0.005,
            "slider-exposure",
            fn(v) { SetExposure(v) },
          ),
        )
        panel_children.push(
          slider_row(
            "Clouds",
            fmt_2dp(m.clouds),
            m.clouds,
            0.0,
            1.0,
            0.01,
            "slider-clouds",
            fn(v) { SetClouds(v) },
          ),
        )
        panel_children.push(
          @UiNative.button(
            "Reset Camera",
            on_press=ResetCamera,
            grow=true,
            testid="btn-reset-camera",
            class="w-full text-xs px-3 py-1.5 rounded-lg bg-white/15 hover:bg-white/25 text-white font-medium",
          ),
        )
      }
      let control_panel = @UiNative.vstack(
        spacing=8.0,
        fill_cross=true,
        padding=@UiHostCore.Insets::all(12.0),
        width=272.0,
        surface=Card,
        corner_radius=12.0,
        border=true,
        testid="ocean-controls",
        class="pointer-events-auto rounded-xl bg-black/55 border border-white/15 p-3 backdrop-blur-md text-white w-[272px] gap-2",
        panel_children,
      )
      @UiNative.zstack(
        grow=true,
        class="w-full h-full relative bg-slate-950 text-white",
        [
          @UiNative.on_input_event(
            @UiNative.gpu_surface(
              grow=true,
              class="w-full h-full",
              focusable=true,
              testid="ocean-gpu",
            ),
            fn(ie) { Some(Input(ie)) },
            wheel=@UiHostCore.WheelCapture::All,
          ),
          @UiNative.vstack(
            grow=true,
            padding=@UiHostCore.Insets::all(16.0),
            justify=SpaceBetween,
            class="w-full h-full pointer-events-box-none p-4 justify-between",
            [
              @UiNative.hstack(
                align=Start,
                justify=SpaceBetween,
                spacing=16.0,
                class="w-full pointer-events-box-none items-start justify-between gap-4",
                [title_card, control_panel],
              ),
              @UiNative.spacer(grow=true),
              @UiNative.label(
                "Drag to orbit · Scroll to zoom",
                role=Caption,
                color=Secondary,
                align=Center,
                testid="ocean-hint",
                class="self-center pointer-events-none text-xs text-white/75 bg-black/40 px-3 py-1 rounded-full",
              ),
            ],
          ),
        ],
      )
    },
  )
}
