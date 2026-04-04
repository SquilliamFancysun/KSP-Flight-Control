# KSP-MATLAB Bridge

A TCP/IP bridge that allows MATLAB to control Kerbal Space Program via kRPC, enabling you to use KSP as a simulation plant for control systems development.

## Architecture

```
MATLAB <--TCP/IP--> Python Bridge Server <--kRPC--> KSP
```

- **Python Bridge Server**: Connects to kRPC and exposes a JSON-based TCP/IP interface
- **MATLAB Client**: Connects to the bridge server and provides a clean MATLAB API
- **Communication**: JSON messages over TCP/IP (default port: 5555)

## Setup

### Prerequisites

1. Kerbal Space Program with kRPC mod installed
2. Python 3.7+ with kRPC package installed
3. MATLAB R2019b or later (for `tcpclient` support)

### Installation

1. **Install Python dependencies**:
   ```powershell
   pip install -r requirements.txt
   ```

2. **Add MATLAB path**: In MATLAB, add the `matlab/` directory to your path:
   ```matlab
   addpath('C:\Dev\GitHub\KSP-Flight-Control\matlab');
   ```

## Quick Start

### Step 1: Start KSP and kRPC Server

1. Launch Kerbal Space Program
2. Load a save with a vessel ready (e.g., on launchpad or in flight)
3. Open kRPC window and click "Start Server"

### Step 2: Start the Bridge Server

In PowerShell/Terminal:
```powershell
python krpc_bridge_server.py
```

You should see:
```
============================================================
kRPC-MATLAB Bridge Server Running
============================================================
Listening on localhost:5555
Connected to vessel: [Your Vessel Name]

Waiting for MATLAB connections...
```

### Step 3: Connect from MATLAB

In MATLAB:
```matlab
% Create bridge instance
bridge = KSPBridge('localhost', 5555);

% Connect
bridge.connect();

% Get telemetry
telemetry = bridge.getTelemetry();
fprintf('Altitude: %.2f m\n', telemetry.altitude);

% Control the vessel
bridge.setThrottle(0.5);  % 50% throttle

% Disconnect when done
bridge.disconnect();
```

## Examples

### Example 1: Basic Telemetry ([example_basic.m](example_basic.m))

Simple script that connects to KSP, reads telemetry for 10 seconds, and plots the results.

```matlab
run('matlab/example_basic.m')
```

### Example 2: Altitude Controller ([example_altitude_controller.m](example_altitude_controller.m))

PID controller that maintains a target altitude. Great starting point for control system development.

```matlab
run('matlab/example_altitude_controller.m')
```

## MATLAB API Reference

### Connection Methods

```matlab
bridge = KSPBridge(host, port)  % Constructor
bridge.connect()                 % Connect to bridge
bridge.disconnect()              % Disconnect
```

### Telemetry Methods

```matlab
telemetry = bridge.getTelemetry()           % Get flight telemetry (surface reference frame)
telemetry = bridge.getOrbitalTelemetry()    % Get flight telemetry (orbital reference frame)
attitude = bridge.getAttitude()             % Get quaternion & angular velocity (surface frame)
attitude = bridge.getOrbitalAttitude()      % Get quaternion & angular velocity (orbital frame)
state = bridge.getState()                   % Get control state
info = bridge.getVesselInfo()               % Get vessel info
```

**Telemetry structure** (returned by both methods):
- `altitude` - Mean altitude (m)
- `speed` - Speed (m/s) - surface speed for getTelemetry(), orbital speed for getOrbitalTelemetry()
- `vertical_speed` - Vertical speed (m/s) - relative to surface or orbital frame
- `heading` - Heading (degrees) - in surface or orbital reference frame
- `pitch` - Pitch angle (degrees) - in surface or orbital reference frame
- `roll` - Roll angle (degrees) - in surface or orbital reference frame
- `apoapsis` - Apoapsis altitude (m)
- `periapsis` - Periapsis altitude (m)
- `time_to_apoapsis` - Time to apoapsis (s)
- `timestamp` - Server timestamp

**Reference Frames**:
- **Surface Reference Frame** (`getTelemetry()`): Velocities and orientations relative to the planet's surface. Use this for atmospheric flight, landing, and surface operations. Matches the navball display in surface mode.
- **Orbital Reference Frame** (`getOrbitalTelemetry()`): Velocities and orientations relative to the orbital path. Use this for orbital maneuvers, rendezvous, and space operations. Matches the navball display in orbital mode.

**Attitude structure** (returned by `getAttitude()` / `getOrbitalAttitude()`):
- `quaternion` - Rotation quaternion (struct with `x`, `y`, `z`, `w` components). Represents the vessel's orientation in the chosen reference frame.
- `angular_velocity` - Angular velocity vector (struct with `x`, `y`, `z` components, rad/s). Represents the vessel's rotational rate in the chosen reference frame.
- `timestamp` - Server timestamp

**Quaternion Convention**: The quaternion $(q_x, q_y, q_z, q_w)$ follows the kRPC/Unity convention (Hamilton quaternion, scalar-last). In MATLAB you can convert it with `q = quaternion(attitude.quaternion.w, attitude.quaternion.x, attitude.quaternion.y, attitude.quaternion.z)` (Aerospace Toolbox uses scalar-first).

**Angular Velocity**: Components $\omega_x, \omega_y, \omega_z$ are in rad/s, resolved in the chosen reference frame axes. For body-rate feedback in an attitude controller, use the surface frame variant during atmospheric flight and the orbital frame variant for space operations.

**State structure** (returned by `getState()`):
- `throttle` - Current throttle setting (0.0 to 1.0)
- `pitch` - Pitch control input (-1.0 to 1.0)
- `yaw` - Yaw control input (-1.0 to 1.0)
- `roll` - Roll control input (-1.0 to 1.0)
- `sas` - SAS enabled (true/false)
- `rcs` - RCS enabled (true/false)
- `gear` - Landing gear extended (true/false)
- `brakes` - Brakes enabled (true/false)
- `timestamp` - Server timestamp

**Vessel Info structure** (returned by `getVesselInfo()`):
- `name` - Vessel name (string)
- `type` - Vessel type (string, e.g., 'Ship', 'Probe', 'Lander')
- `situation` - Current situation (string, e.g., 'Flying', 'Orbiting', 'Landed')
- `mass` - Total mass (kg)
- `dry_mass` - Dry mass without fuel (kg)
- `crew_count` - Number of crew members (integer)
- `body` - Name of celestial body (string, e.g., 'Kerbin', 'Mun')

### Control Methods

```matlab
bridge.setThrottle(value)                    % value: 0.0 to 1.0
bridge.setPitchYawRoll(pitch, yaw, roll)    % values: -1.0 to 1.0
bridge.activateStage()                       % Activate next stage
bridge.setSAS(enabled)                       % true/false
bridge.setRCS(enabled)                       % true/false
bridge.setGear(extended)                     % true/false
bridge.setBrakes(enabled)                    % true/false
```

### Autopilot Methods

```matlab
bridge.autopilotEngage()                     % Engage autopilot
bridge.autopilotDisengage()                  % Disengage autopilot
bridge.autopilotTarget(pitch, heading, roll) % Set target orientation
```

**Autopilot parameters**:
- `pitch`: 0-90° (90 = straight up, 0 = horizontal)
- `heading`: 0-360° (0/360 = north, 90 = east, 180 = south, 270 = west)
- `roll`: 0-360° (roll angle)

## Control System Development Workflow

### 1. System Identification

Create a script to collect input-output data for system identification:

```matlab
% Apply step inputs and record response
bridge.setThrottle(0.5);
data = collectData(bridge, 30); % 30 seconds

% Use MATLAB System Identification Toolbox
data_iddata = iddata(data.altitude, data.throttle, dt);
sys = tfest(data_iddata, 2, 1); % Estimate 2nd order transfer function
```

### 2. Controller Design

Design controllers using MATLAB Control System Toolbox:

```matlab
% Design PID controller
C = pidtune(sys, 'PID');

% Or use other methods
C = lqr(A, B, Q, R);  % LQR
sisotool(sys);         % Interactive tuning
```

### 3. Simulation

Test your controller in Simulink or MATLAB before deploying to KSP:

```matlab
% Create closed-loop system
sys_cl = feedback(C * sys, 1);

% Simulate response
step(sys_cl);
```

### 4. Real-time Implementation

Deploy your controller to KSP:

```matlab
% Control loop
while true
    telemetry = bridge.getTelemetry();
    error = targetAltitude - telemetry.altitude;
    u = pidController(error, dt);
    bridge.setThrottle(u);
    pause(dt);
end
```

### 5. Simulink Attitude Controller

The quaternion and angular velocity data enable full 6-DOF attitude control in Simulink. A typical workflow:

```matlab
% In a MATLAB Function block or script called from Simulink
bridge = KSPBridge('localhost', 5555);
bridge.connect();

% Read attitude state
attitude = bridge.getAttitude();
q = quaternion(attitude.quaternion.w, attitude.quaternion.x, ...
               attitude.quaternion.y, attitude.quaternion.z);
omega = [attitude.angular_velocity.x; ...
         attitude.angular_velocity.y; ...
         attitude.angular_velocity.z];

% Define target quaternion (e.g., prograde, normal, radial)
q_target = quaternion(1, 0, 0, 0);  % identity = aligned with reference frame

% Compute quaternion error
q_err = conj(q_target) * q;

% Extract error vector (small-angle approx: 2 * vector part)
err = 2 * compact(q_err);  % [w x y z]
err_vec = err(2:4);         % vector part

% PD attitude controller
Kp = 2.0; Kd = 0.5;
torque_cmd = -Kp * err_vec' - Kd * omega;

% Apply as pitch/yaw/roll commands (normalize to [-1, 1])
bridge.setPitchYawRoll(...
    max(-1, min(1, torque_cmd(1))), ...
    max(-1, min(1, torque_cmd(2))), ...
    max(-1, min(1, torque_cmd(3))));
```

This architecture supports generalized attitude controllers including quaternion-feedback PD, LQR on the linearized attitude dynamics, sliding-mode controllers, and nonlinear approaches like feedback linearization.

## Advanced Features

### High-Frequency Data Collection

The bridge uses kRPC streams for efficient data access. You can achieve update rates of 10-20 Hz easily:

```matlab
dt = 0.05; % 20 Hz
for i = 1:200
    tic;
    telemetry = bridge.getTelemetry();
    % ... process data ...
    pause(max(0, dt - toc));
end
```

### Multiple Clients

The bridge supports multiple simultaneous MATLAB connections, useful for:
- One client for control
- Another for data logging
- Third for visualization

### Custom Commands

You can extend the bridge server with custom commands by editing `krpc_bridge_server.py` in the `handle_command()` method.

## Troubleshooting

### Connection Refused

- Ensure the Python bridge server is running
- Check that the port (5555) is not blocked by firewall
- Verify host and port match in both server and MATLAB client

### Slow Response

- The bridge uses streams for efficiency, but network latency exists
- Typical round-trip time is 5-20ms
- For high-frequency control (>20 Hz), consider running MATLAB on the same machine as KSP

### Control Not Working

- Verify vessel has control (not on rails, not out of fuel)
- Check SAS and other autopilot features aren't fighting your commands
- Disable SAS if you want manual control: `bridge.setSAS(false)`

### MATLAB tcpclient Error

- MATLAB R2019b or later required for `tcpclient`
- For older MATLAB, you can use `tcpip` (legacy) or Java sockets

## Example Applications

### Recommended Projects

1. **Altitude Hold Controller** - PID control to maintain altitude (see example)
2. **Soft Landing Controller** - Automated landing with thrust control
3. **Attitude Control** - Quaternion-based 3-axis orientation control using `getAttitude()`
4. **Orbital Insertion** - Automated gravity turn and circularization
5. **Rendezvous and Docking** - Autonomous approach and docking
6. **Adaptive Control** - Real-time parameter estimation and control
7. **Model Predictive Control (MPC)** - Optimal control with constraints

### Control Theory Concepts to Explore

- PID tuning (Ziegler-Nichols, Cohen-Coon, etc.)
- State-space control (LQR, LQG)
- Optimal control
- Robust control (H∞, μ-synthesis)
- Nonlinear control (feedback linearization, sliding mode)
- Adaptive control
- Model predictive control

## Protocol Specification

### Message Format

All messages are JSON-encoded with newline terminator:

**Request**:
```json
{"command": "get_telemetry", "args": {}}\n
```

**Response** (success):
```json
{"status": "ok", "data": {...}}\n
```

**Response** (error):
```json
{"status": "error", "message": "error description"}\n
```

### Available Commands

**Telemetry Commands:**
- `get_telemetry` - Get flight telemetry in surface reference frame
- `get_telemetry_orbital` - Get flight telemetry in orbital reference frame
- `get_attitude` - Get quaternion orientation and angular velocity (surface frame)
- `get_attitude_orbital` - Get quaternion orientation and angular velocity (orbital frame)
- `get_state` - Get current control state
- `get_vessel_info` - Get vessel information

**Control Commands:**
- `set_throttle` - Set throttle (args: `value` 0.0-1.0)
- `set_pitch_yaw_roll` - Set control inputs (args: `pitch`, `yaw`, `roll` each -1.0 to 1.0)
- `activate_stage` - Activate next stage
- `set_sas` - Enable/disable SAS (args: `enabled` true/false)
- `set_rcs` - Enable/disable RCS (args: `enabled` true/false)
- `set_gear` - Extend/retract landing gear (args: `extended` true/false)
- `set_brakes` - Enable/disable brakes (args: `enabled` true/false)

**Autopilot Commands:**
- `autopilot_engage` - Engage autopilot
- `autopilot_disengage` - Disengage autopilot
- `autopilot_target` - Set target orientation (args: `pitch`, `heading`, `roll`)

**Utility Commands:**
- `ping` - Test connection (returns "pong")

See [krpc_bridge_server.py](krpc_bridge_server.py) for implementation details.

## Performance

- **Latency**: ~5-20ms round-trip (localhost)
- **Throughput**: 100+ commands/sec
- **Update Rate**: 10-20 Hz recommended for control loops
- **Multiple Clients**: Supported (thread-safe)

## Tips for Control System Design

1. **Start Simple**: Begin with single-input, single-output (SISO) systems like altitude or throttle control
2. **Tune in KSP**: PID gains will depend heavily on vehicle characteristics - tune in the actual environment
3. **Use SAS Wisely**: KSP's SAS can help with attitude stability while you control other axes
4. **Log Everything**: Record all data for post-flight analysis
5. **Test Incrementally**: Verify each component works before combining them
6. **Handle Staging**: Account for mass changes and thrust changes during staging events
7. **Consider Constraints**: Remember throttle is [0,1], control surfaces saturate, etc.

## Resources

- [kRPC Documentation](https://krpc.github.io/krpc/)
- [MATLAB Control System Toolbox](https://www.mathworks.com/products/control.html)
- [MATLAB System Identification Toolbox](https://www.mathworks.com/products/sysid.html)

---

**Happy Controlling! 🚀📈**
