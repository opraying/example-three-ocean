///|
fn ocean_deg(d : Double) -> Double {
  d * @cmath.PI / 180.0
}

///|
/// Tileable procedural RGBA8 water normal map so Native Metal and offline
/// browser contexts render wave reflections without external texture fetches.
fn ocean_water_normals() -> @core.Texture {
  let size = 256
  let data : Array[Double] = []
  for y in 0..<size {
    for x in 0..<size {
      let u = x.to_double() / size.to_double() * @cmath.PI * 2.0
      let v = y.to_double() / size.to_double() * @cmath.PI * 2.0
      let dhx = @cmath.cos(u * 3.0) * 0.45 +
        @cmath.cos(u * 5.0 + v * 2.0) * 0.3 +
        @cmath.cos(u * 2.0 - v * 3.0) * 0.35
      let dhy = @cmath.sin(v * 4.0 + u) * 0.4 +
        @cmath.sin(v * 6.0 - u * 2.0) * 0.3 +
        @cmath.sin(v * 3.0 + u * 3.0) * 0.3
      let inv_len = 1.0 / (dhx * dhx + dhy * dhy + 1.0).sqrt()
      data.push((-dhx * inv_len * 0.5 + 0.5) * 255.0)
      data.push((dhy * inv_len * 0.5 + 0.5) * 255.0)
      data.push((inv_len * 0.5 + 0.5) * 255.0)
      data.push(255.0)
    }
  }
  let texture = @core.DataTexture::new(
    data=@core.TypedArray::uint8(data),
    width=size,
    height=size,
  )
  texture.wrap_s = @core.RepeatWrapping
  texture.wrap_t = @core.RepeatWrapping
  texture.set_needs_update(true)
  texture
}

///|
#cfg(target="native")
fn ocean_platform_backend_label(_renderer : @nodes.Renderer) -> String {
  "WebGPU (Metal)"
}

///|
#cfg(target="js")
fn ocean_platform_backend_label(renderer : @nodes.Renderer) -> String {
  if renderer.backend.has_flag("isWebGPUBackend") {
    "WebGPU"
  } else {
    "WebGL 2"
  }
}

///|
/// Advance three.mbt's per-frame state once per host frame (native only).
/// Native has no requestAnimationFrame (the native `request_animation_frame`
/// drops its callback), so `NodeFrame.frame_id` would stay at 1 and every
/// once-per-frame node — the `pass()` scene pass and the WaterMesh reflector
/// inside it, `time` — would run only on the first frame: no reflection,
/// frozen knot and water. Mirrors the browser `Animation` rAF `update()`.
#cfg(target="native")
fn ocean_tick_frame(renderer : @nodes.Renderer) -> Unit {
  if renderer.info.auto_reset {
    renderer.info.reset()
  }
  let frame = renderer._nodes().node_frame
  frame.update()
  renderer.info.frame = frame.frame_id
}

///|
/// Browser: the renderer's rAF animation loop already advances the frame.
#cfg(target="js")
fn ocean_tick_frame(_renderer : @nodes.Renderer) -> Unit {
  ()
}

///|
/// Portable Three.js WebGPU Golden Hour ocean runtime shared across macOS
/// (native Metal via shared WebGpuCanvasHub) and Web (`navigator.gpu`).
pub struct OceanEngine {
  priv renderer : @nodes.Renderer
  priv pipeline : @nodes.RenderPipeline
  priv camera : @core.Object3D
  priv knot : @core.Object3D
  priv sky_data : @objects.SkyMesh
  priv orbit : OrbitState
  priv env_target : Ref[@core.RenderTarget?]
  priv update_sun_fn : (Double, Double) -> Unit
  priv mut ready : Bool
  priv mut disposed : Bool
  priv mut backend : String
  priv mut cycle : Bool
  priv mut elevation : Double
  priv mut azimuth : Double
  priv mut sun_dirty : Bool
  priv mut time : Double
  priv mut last_bake : Double
  priv mut frames : Int32
}

///|
fn ocean_engine_init(
  renderer : @nodes.Renderer,
  width : Double,
  height : Double,
  pixel_ratio : Double,
  on_ready : ((Result[String, String]) -> Unit)?,
) -> OceanEngine {
  let w = width.max(1.0)
  let h = height.max(1.0)
  let pr = if pixel_ratio > 0.0 { pixel_ratio } else { 1.0 }
  renderer.tone_mapping = @core.ACESFilmicToneMapping
  renderer.tone_mapping_exposure = 0.35
  renderer.set_pixel_ratio(pr)
  renderer.set_size(w, h, update_style=false)

  let scene = @core.Scene::new()
  let camera = @core.PerspectiveCamera::new(
    fov=55.0,
    aspect=w / h,
    near=1.0,
    far=20000.0,
  )
  let orbit = OrbitState::new()
  orbit.update(0.0, camera)

  let water = @objects.WaterMesh::new(
    Some(@geometries.PlaneGeometry::new(width=10000.0, height=10000.0)),
    water_normals=ocean_water_normals(),
    sun_direction=@math.Vector3::new(0.0, 1.0, 0.0),
    sun_color=0xffffff,
    water_color=0x001e0f,
    distortion_scale=3.7,
  )
  ignore(water.rotation.set(-@cmath.PI / 2.0, 0.0, 0.0))
  ignore(scene.add(water))
  let water_data = @objects.WaterMesh::of(water).unwrap()

  let sky = @objects.SkyMesh::new()
  ignore(sky.scale.set(10000.0, 10000.0, 10000.0))
  ignore(scene.add(sky))
  let sky_data = @objects.SkyMesh::of(sky).unwrap()
  @nodes.InputNode::set_value(sky_data.turbidity, Number(10.0))
  @nodes.InputNode::set_value(sky_data.rayleigh, Number(2.0))
  @nodes.InputNode::set_value(sky_data.mie_coefficient, Number(0.005))
  @nodes.InputNode::set_value(sky_data.mie_directional_g, Number(0.8))
  @nodes.InputNode::set_value(sky_data.cloud_coverage, Number(0.4))
  @nodes.InputNode::set_value(sky_data.cloud_density, Number(0.5))
  @nodes.InputNode::set_value(sky_data.cloud_elevation, Number(0.5))

  let chrome = @core.MeshStandardMaterial::new()
  chrome.roughness = Some(0.05)
  chrome.metalness = Some(1.0)
  chrome.env_map_intensity = Some(0.8)
  match chrome.color {
    Some(color) => ignore(color.set(0.16, 0.16, 0.18))
    None => ()
  }
  let knot = @core.Mesh::new(
    geometry=@geometries.TorusKnotGeometry::new(
      radius=11.0,
      tube=3.2,
      tubular_segments=200.0,
      radial_segments=32.0,
    ),
    material=Single(chrome),
  )
  ignore(scene.add(knot))

  @tsl.load_display_bloom_node()
  let pipeline = @nodes.RenderPipeline::new(renderer)
  let scene_pass = @nodes.pass(scene, camera)
  let scene_color = scene_pass.get_texture_node()
  pipeline.output_node = scene_color.add(
    @tsl.bloom(scene_color, strength=0.18, radius=0.2, threshold=0.0),
  )

  let pmrem = @nodes.PMREMGenerator::new(renderer)
  let env_scene = @core.Scene::new()
  let env_target : Ref[@core.RenderTarget?] = { val: None, }
  let sun = @math.Vector3::new(0.0, 0.0, 0.0)
  let update_sun_fn = fn(elev : Double, az : Double) {
    ignore(
      sun.set_from_spherical_coords(1.0, ocean_deg(90.0 - elev), ocean_deg(az)),
    )
    @nodes.InputNode::set_value(sky_data.sun_position, Vector3(sun.clone()))
    @nodes.InputNode::set_value(
      water_data.sun_direction,
      Vector3(sun.clone().normalize()),
    )
    // Reuse one RenderTarget across sky bakes to avoid material pipeline recompilation hitches.
    ignore(env_scene.add(sky))
    let target = pmrem.from_scene(env_scene, render_target?=env_target.val)
    ignore(scene.add(sky))
    scene.as_scene().environment = Some(target.texture())
    env_target.val = Some(target)
  }

  let engine : OceanEngine = {
    renderer,
    pipeline,
    camera,
    knot,
    sky_data,
    orbit,
    env_target,
    update_sun_fn,
    ready: false,
    disposed: false,
    backend: "Initializing WebGPU...",
    cycle: true,
    elevation: 4.0,
    azimuth: 180.0,
    sun_dirty: true,
    time: 0.0,
    last_bake: -1.0,
    frames: 0,
  }
  renderer.init(on_done=fn(err) {
    if engine.disposed {
      return
    }
    match err {
      None => {
        let label = ocean_platform_backend_label(renderer)
        engine.backend = label
        engine.ready = true
        (engine.update_sun_fn)(engine.elevation, engine.azimuth)
        engine.sun_dirty = false
        engine.last_bake = engine.time
        match on_ready {
          Some(cb) => cb(Ok(label))
          None => ()
        }
      }
      Some(msg) => {
        engine.backend = "Init failed: " + msg
        match on_ready {
          Some(cb) => cb(Err(msg))
          None => ()
        }
      }
    }
  })
  engine
}

///|
#cfg(target="native")
pub fn OceanEngine::new_native(
  device : @wgpu.GpuDevice,
  context : @wgpu.GpuCanvasContext,
  width : Double,
  height : Double,
  pixel_ratio : Double,
  on_ready? : (Result[String, String]) -> Unit,
) -> OceanEngine {
  let renderer = @webgpu.WebGPURenderer::new(
    device=@three_gpu.GPUDevice::from_native(device),
    context=@three_gpu.GPUCanvasContext::from_native(context),
  )
  ocean_engine_init(renderer, width, height, pixel_ratio, on_ready)
}

///|
#cfg(target="js")
pub fn OceanEngine::new_web(
  canvas : @core.JsValue,
  width : Double,
  height : Double,
  pixel_ratio : Double,
  on_ready? : (Result[String, String]) -> Unit,
) -> OceanEngine {
  let renderer = @webgpu.WebGPURenderer::new(canvas~)
  ocean_engine_init(renderer, width, height, pixel_ratio, on_ready)
}

///|
pub fn OceanEngine::set_sun(
  self : OceanEngine,
  elevation : Double,
  azimuth : Double,
) -> Unit {
  self.elevation = elevation
  self.azimuth = azimuth
  self.cycle = false
  self.sun_dirty = true
}

///|
pub fn OceanEngine::set_cycle(self : OceanEngine, on : Bool) -> Unit {
  self.cycle = on
  if on {
    self.sun_dirty = true
  }
}

///|
pub fn OceanEngine::set_exposure(self : OceanEngine, exposure : Double) -> Unit {
  self.renderer.tone_mapping_exposure = exposure
}

///|
pub fn OceanEngine::set_clouds(self : OceanEngine, coverage : Double) -> Unit {
  @nodes.InputNode::set_value(
    self.sky_data.cloud_coverage,
    Number(coverage.min(1.0).max(0.0)),
  )
  self.sun_dirty = true
}

///|
pub fn OceanEngine::reset_camera(self : OceanEngine) -> Unit {
  self.orbit.reset()
  self.orbit.update(0.0, self.camera)
}

///|
pub fn OceanEngine::resize(
  self : OceanEngine,
  width : Double,
  height : Double,
  pixel_ratio : Double,
) -> Unit {
  let w = width.max(1.0)
  let h = height.max(1.0)
  let pr = if pixel_ratio > 0.0 { pixel_ratio } else { 1.0 }
  self.renderer.set_pixel_ratio(pr)
  self.renderer.set_size(w, h, update_style=false)
  self.camera.as_perspective_camera().aspect = w / h
  self.camera.update_projection_matrix()
}

///|
pub fn OceanEngine::tick(self : OceanEngine, dt : Double) -> Bool {
  if !self.ready || self.disposed {
    return false
  }
  let step = dt.min(0.25).max(0.0)
  self.time += step
  if self.cycle {
    self.elevation = 5.5 + 6.5 * @cmath.sin(self.time * 0.09)
    if self.time - self.last_bake > 0.5 {
      self.sun_dirty = true
    }
  }
  if self.sun_dirty &&
    (self.last_bake < 0.0 || self.time - self.last_bake > 0.5 || !self.cycle) {
    (self.update_sun_fn)(self.elevation, self.azimuth)
    self.sun_dirty = false
    self.last_bake = self.time
  }
  ignore(
    self.knot.position.set(0.0, 26.0 + 4.0 * @cmath.sin(self.time * 0.7), 0.0),
  )
  ignore(self.knot.rotation.set(self.time * 0.3, self.time * 0.37, 0.0))
  self.orbit.update(step, self.camera)
  ocean_tick_frame(self.renderer)
  self.pipeline.render()
  self.frames += 1
  true
}

///|
pub fn OceanEngine::on_input(
  self : OceanEngine,
  ev : @UiHostCore.InputEvent,
) -> Unit {
  self.orbit.on_input(ev)
}

///|
pub fn OceanEngine::backend_label(self : OceanEngine) -> String {
  self.backend
}

///|
pub fn OceanEngine::is_ready(self : OceanEngine) -> Bool {
  self.ready
}

///|
pub fn OceanEngine::frame_count(self : OceanEngine) -> Int32 {
  self.frames
}

///|
pub fn OceanEngine::dispose(self : OceanEngine) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.ready = false
  match self.env_target.val {
    Some(rt) => {
      rt.dispose()
      self.env_target.val = None
    }
    None => ()
  }
  self.renderer.dispose()
}
