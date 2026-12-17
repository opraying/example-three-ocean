///|
/// Portable spherical orbit controller with damping and zoom clamping.
pub struct OrbitState {
  target_x : Double
  target_y : Double
  target_z : Double
  init_radius : Double
  init_azimuth : Double
  init_polar : Double
  min_radius : Double
  max_radius : Double
  min_polar : Double
  max_polar : Double
  rotate_speed : Double
  damping_rate : Double
  mut radius : Double
  mut azimuth : Double
  mut polar : Double
  mut vel_az : Double
  mut vel_pol : Double
  mut dragging : Bool
  mut last_x : Double
  mut last_y : Double
}

///|
pub fn OrbitState::new() -> OrbitState {
  let tx = 0.0
  let ty = 12.0
  let tz = 0.0
  let dx = 70.0 - tx
  let dy = 24.0 - ty
  let dz = 130.0 - tz
  let radius = (dx * dx + dy * dy + dz * dz).sqrt()
  let azimuth = @cmath.atan2(dx, dz)
  let polar = @cmath.acos((dy / radius).min(1.0).max(-1.0))
  {
    target_x: tx,
    target_y: ty,
    target_z: tz,
    init_radius: radius,
    init_azimuth: azimuth,
    init_polar: polar,
    min_radius: 32.0,
    max_radius: 320.0,
    min_polar: 0.08,
    max_polar: @cmath.PI * 0.495,
    rotate_speed: 0.006,
    damping_rate: 8.0,
    radius,
    azimuth,
    polar,
    vel_az: 0.0,
    vel_pol: 0.0,
    dragging: false,
    last_x: 0.0,
    last_y: 0.0,
  }
}

///|
pub fn OrbitState::reset(self : OrbitState) -> Unit {
  self.radius = self.init_radius
  self.azimuth = self.init_azimuth
  self.polar = self.init_polar
  self.vel_az = 0.0
  self.vel_pol = 0.0
  self.dragging = false
}

///|
pub fn OrbitState::on_input(
  self : OrbitState,
  ev : @UiHostCore.InputEvent,
) -> Unit {
  match ev {
    Pointer(p) =>
      match p.phase {
        Down => {
          self.dragging = true
          self.last_x = p.x
          self.last_y = p.y
          self.vel_az = 0.0
          self.vel_pol = 0.0
        }
        Move =>
          if self.dragging || p.pressed {
            if !self.dragging {
              self.dragging = true
              self.last_x = p.x
              self.last_y = p.y
              return
            }
            let dx = p.x - self.last_x
            let dy = p.y - self.last_y
            self.last_x = p.x
            self.last_y = p.y
            let daz = -dx * self.rotate_speed
            let dpol = -dy * self.rotate_speed
            self.azimuth += daz
            self.polar = (self.polar + dpol)
              .min(self.max_polar)
              .max(self.min_polar)
            self.vel_az = daz * 30.0
            self.vel_pol = dpol * 30.0
          }
        Up => self.dragging = false
        Cancel => {
          self.dragging = false
          self.vel_az = 0.0
          self.vel_pol = 0.0
        }
        Enter | Leave => ()
      }
    Wheel(w) =>
      self.radius = (self.radius * @cmath.exp(-w.dy * 0.0012))
        .min(self.max_radius)
        .max(self.min_radius)
    Magnify(m) =>
      self.radius = (self.radius * @cmath.exp(-m.delta * 1.5))
        .min(self.max_radius)
        .max(self.min_radius)
    Key(_) | Focus(_) => ()
  }
}

///|
pub fn OrbitState::position(self : OrbitState) -> (Double, Double, Double) {
  let sin_pol = @cmath.sin(self.polar)
  let x = self.target_x + self.radius * sin_pol * @cmath.sin(self.azimuth)
  let y = self.target_y + self.radius * @cmath.cos(self.polar)
  let z = self.target_z + self.radius * sin_pol * @cmath.cos(self.azimuth)
  (x, y, z)
}

///|
pub fn OrbitState::update(
  self : OrbitState,
  dt : Double,
  camera : @core.Object3D,
) -> Unit {
  if !self.dragging && (self.vel_az != 0.0 || self.vel_pol != 0.0) {
    let step = dt.min(0.05).max(0.0)
    self.azimuth += self.vel_az * step
    self.polar = (self.polar + self.vel_pol * step)
      .min(self.max_polar)
      .max(self.min_polar)
    let decay = @cmath.exp(-self.damping_rate * step)
    self.vel_az *= decay
    self.vel_pol *= decay
    if self.vel_az.abs() < 1.0e-5 {
      self.vel_az = 0.0
    }
    if self.vel_pol.abs() < 1.0e-5 {
      self.vel_pol = 0.0
    }
  }
  let (x, y, z) = self.position()
  ignore(camera.position.set(x, y, z))
  camera.look_at(
    @math.Vector3::new(self.target_x, self.target_y, self.target_z),
  )
}
