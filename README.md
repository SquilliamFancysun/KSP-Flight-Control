# KSP Flight Control

Python scripts for controlling Kerbal Space Program via the kRPC mod.

## Prerequisites

1. **Kerbal Space Program** with the **kRPC mod** installed
   - Download kRPC from: https://krpc.github.io/krpc/
   - Install the mod in your KSP GameData folder

2. **Python 3.7+** installed on your system

## Setup

### 1. Create a Virtual Environment (Recommended)

```powershell
python -m venv venv
.\venv\Scripts\Activate.ps1
```

### 2. Install Dependencies

```powershell
pip install -r requirements.txt
```

## Running Scripts

### Starting the kRPC Server

1. Launch Kerbal Space Program
2. Load a save or start a new game
3. Open the kRPC window (usually accessible from the toolbar)
4. Click "Start Server"
5. Note the connection details (default is localhost:50000)

### Running Example Scripts

#### Hello kRPC (Simple Connection Test)
```powershell
python hello_krpc.py
```

#### Telemetry Display
```powershell
python example_telemetry.py
```
Displays real-time altitude, apoapsis, and periapsis for 30 seconds.

#### Automated Launch
```powershell
python example_launch.py
```
Performs an automated launch with gravity turn to reach 80km apoapsis.

**⚠️ Warning:** Make sure you have a launchable vessel on the pad before running!

## MATLAB Integration 🎓

**NEW!** Use KSP as a simulation plant for MATLAB control systems development!

The project includes a **TCP/IP bridge server** that allows MATLAB to control KSP in real-time, perfect for:
- Control system design and testing
- System identification
- PID tuning and optimization
- Quaternion-based attitude control (Simulink compatible)
- Advanced control strategies (LQR, MPC, adaptive control)
- Educational demonstrations

### Quick Start (MATLAB)

1. Start the bridge server:
   ```powershell
   python krpc_bridge_server.py
   ```

2. In MATLAB:
   ```matlab
   addpath('matlab');
   bridge = KSPBridge('localhost', 5555);
   bridge.connect();
   
   % Get telemetry (surface or orbital reference frame)
   telemetry = bridge.getTelemetry();           % Surface frame
   orbitalTel = bridge.getOrbitalTelemetry();  % Orbital frame
   
   % Get attitude (quaternion + angular velocity)
   attitude = bridge.getAttitude();             % Surface frame
   q = attitude.quaternion;                     % (x, y, z, w)
   omega = attitude.angular_velocity;           % (x, y, z) rad/s
   
   % Control the vessel
   bridge.setThrottle(0.5);
   bridge.disconnect();
   ```

See **[MATLAB_BRIDGE.md](MATLAB_BRIDGE.md)** for complete documentation, examples, and control system development guide.

## Project Structure

```
KSP-Flight-Control/
├── README.md                     # This file
├── MATLAB_BRIDGE.md              # MATLAB integration guide
├── requirements.txt              # Python dependencies
├── .gitignore                    # Git ignore rules
├── hello_krpc.py                 # Simple connection test
├── example_telemetry.py          # Display vessel telemetry
├── example_launch.py             # Automated launch sequence
├── krpc_bridge_server.py         # MATLAB-KSP bridge server
├── matlab/                       # MATLAB client and examples
│   ├── KSPBridge.m               # MATLAB client class
│   ├── example_basic.m           # Basic telemetry example
│   ├── example_altitude_controller.m  # PID controller
│   ├── example_system_id.m       # System identification
│   └── README.md                 # MATLAB documentation
└── scripts/                      # Your custom scripts
    └── README.md
```

## Creating Your Own Scripts

Basic template for connecting to KSP:

```python
import krpc

# Connect to KSP
conn = krpc.connect(name='My Script')
vessel = conn.space_center.active_vessel

# Your code here
print(f"Controlling: {vessel.name}")

# Don't forget to close when done
conn.close()
```

## Useful Resources

- **kRPC Documentation:** https://krpc.github.io/krpc/
- **kRPC Python Client API:** https://krpc.github.io/krpc/python/api.html
- **Example Scripts:** https://krpc.github.io/krpc/tutorials.html

## Common Issues

### Connection Refused
- Make sure KSP is running
- Verify the kRPC server is started in-game
- Check firewall settings

### Module Not Found
- Activate your virtual environment
- Run `pip install -r requirements.txt`

### Script Errors During Execution
- Ensure you have an active vessel
- Some scripts require specific vessel configurations (e.g., launch scripts need SRBs and engines)

## Tips

1. **Use Streams:** For frequently accessed data, use `conn.add_stream()` for better performance
2. **Auto-Pilot:** The kRPC auto-pilot is great for simple maneuvers but may need tuning for complex tasks
3. **Reference Frames:** Understanding reference frames is crucial for navigation
4. **Save Often:** Test scripts on saved games so you can revert if things go wrong!

## Contributing

Feel free to add your own scripts to the `scripts/` directory and share your automation!

---

**Happy Flying! 🚀**
