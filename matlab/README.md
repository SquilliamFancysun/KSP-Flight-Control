# MATLAB Scripts for KSP Control

This directory contains MATLAB code for controlling KSP via the Python bridge server.

## Files

### Core Class
- **KSPBridge.m** - Main MATLAB class for communicating with the bridge server

### Examples

1. **example_basic.m** - Basic connection and telemetry plotting
   - Simple start: connects, reads data, plots results
   - Good for testing your setup

2. **example_altitude_controller.m** - PID altitude controller
   - Maintains target altitude using PID control
   - Demonstrates closed-loop control implementation
   - Includes performance analysis and plotting

3. **example_system_id.m** - System identification via step response
   - Applies step inputs to throttle
   - Records altitude response
   - Performs system identification (requires System ID Toolbox)
   - Saves data for offline analysis

## Getting Started

### Add to MATLAB Path

In MATLAB:
```matlab
addpath('C:\Dev\GitHub\KSP-Flight-Control\matlab');
savepath;  % Save path permanently (optional)
```

Or add to your `startup.m` file.

### Basic Usage

```matlab
% Create and connect
bridge = KSPBridge('localhost', 5555);
bridge.connect();

% Get data (surface reference frame)
telemetry = bridge.getTelemetry();

% Get data (orbital reference frame)
orbitalTelemetry = bridge.getOrbitalTelemetry();

% Get attitude for attitude control (quaternion + angular velocity)
attitude = bridge.getAttitude();              % Surface frame
orbitalAtt = bridge.getOrbitalAttitude();     % Orbital frame
q = attitude.quaternion;                       % struct: x, y, z, w
omega = attitude.angular_velocity;             % struct: x, y, z (rad/s)

% Get vessel info
info = bridge.getVesselInfo();

% Control vessel
bridge.setThrottle(0.75);
bridge.activateStage();

% Clean up
bridge.disconnect();
```

## Running Examples

Make sure the Python bridge server is running first!

```matlab
% Example 1: Basic telemetry
run('example_basic.m')

% Example 2: Altitude controller
run('example_altitude_controller.m')

% Example 3: System identification
run('example_system_id.m')
```

## Creating Your Own Scripts

Template for a control script:

```matlab
% Your script
clear all; close all; clc;

%% Connect
bridge = KSPBridge('localhost', 5555);
bridge.connect();

%% Your control logic here
try
    while true
        telemetry = bridge.getTelemetry();
        
        % Calculate control
        u = yourController(telemetry);
        
        % Apply control
        bridge.setThrottle(u);
        
        pause(0.1);  % 10 Hz update
    end
catch ME
    fprintf('Stopped: %s\n', ME.message);
end

%% Disconnect
bridge.disconnect();
```

## Requirements

- MATLAB R2019b or later (for `tcpclient` support)
- No additional toolboxes required for basic operation
- Aerospace Toolbox (optional, for `quaternion` class used in attitude control)
- Simulink (optional, for real-time attitude controller deployment)
- System Identification Toolbox (optional, for example_system_id.m)
- Control System Toolbox (optional, for advanced controller design)

## Tips

1. **Always call connect() before using the bridge**
2. **Always call disconnect() when done** (or use try-catch-finally)
3. **Check that the Python bridge server is running**
4. **Start with low gains** when tuning controllers
5. **Log your data** for post-flight analysis
6. **Test on saved games** so you can revert if needed

## Common Issues

**Error: Unable to connect**
- Check that Python bridge server is running
- Verify port number (default: 5555)
- Check firewall settings

**Slow performance**
- Reduce control loop frequency
- Check network latency
- Ensure KSP isn't lagging

**Control not responding**
- Disable SAS: `bridge.setSAS(false)`
- Check that vessel has control authority
- Verify throttle limits are correct

## Next Steps

1. Run the basic example to verify connection
2. Try the altitude controller
3. Perform system identification on your vehicle
4. Design your own controllers!
5. Explore advanced topics: MPC, adaptive control, etc.

---

See [MATLAB_BRIDGE.md](../MATLAB_BRIDGE.md) for complete documentation.
