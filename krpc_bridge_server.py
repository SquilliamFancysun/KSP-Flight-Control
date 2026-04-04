"""
kRPC-MATLAB Bridge Server

This server acts as a bridge between MATLAB and KSP via kRPC.
It accepts TCP/IP connections from MATLAB and translates commands to kRPC calls.

Protocol: JSON-based request/response over TCP/IP
Default Port: 5555

Message Format:
Request:  {"command": "get_telemetry", "args": {...}}
Response: {"status": "ok", "data": {...}} or {"status": "error", "message": "..."}
"""

import socket
import json
import struct
import threading
import time
import krpc
from typing import Dict, Any

# ── UDP fast-path frame definitions ──────────────────────────────────────
# Telemetry frame: header (8 B) + 29 doubles (232 B) = 240 bytes
#   Header : magic(uint16) version(uint8) pad(uint8) sequence(uint32)
#   Doubles:
#     [ 0] timestamp           [ 1] altitude            [ 2] surface_speed
#     [ 3] vertical_speed      [ 4] heading             [ 5] pitch
#     [ 6] roll                [ 7] quat_s.x            [ 8] quat_s.y
#     [ 9] quat_s.z            [10] quat_s.w            [11] omega_s.x
#     [12] omega_s.y           [13] omega_s.z           [14] apoapsis
#     [15] periapsis           [16] time_to_apoapsis    [17] orbital_speed
#     [18] orbital_vert_speed  [19] orbital_heading     [20] orbital_pitch
#     [21] orbital_roll        [22] quat_o.x            [23] quat_o.y
#     [24] quat_o.z            [25] quat_o.w            [26] omega_o.x
#     [27] omega_o.y           [28] omega_o.z
#
# Command frame: header (8 B) + 4 doubles (32 B) = 40 bytes
#   Doubles: throttle, pitch, yaw, roll

UDP_TELEM_MAGIC = 0x4B53   # 'KS'
UDP_CMD_MAGIC   = 0x4D43   # 'MC'
UDP_VERSION     = 1

UDP_TELEM_FMT  = '<HBBI29d'
UDP_TELEM_SIZE = struct.calcsize(UDP_TELEM_FMT)   # 240 bytes

UDP_CMD_FMT    = '<HBBI4d'
UDP_CMD_SIZE   = struct.calcsize(UDP_CMD_FMT)      # 40 bytes


class KRPCBridge:
    """Bridge between MATLAB and kRPC"""
    
    def __init__(self, host='localhost', port=5555,
                 udp_telem_host='localhost', udp_telem_port=5556,
                 udp_cmd_port=5557, udp_rate=50):
        self.host = host
        self.port = port
        self.running = False
        self.krpc_conn = None
        self.vessel = None
        self.streams = {}
        # UDP fast-path settings
        self.udp_telem_host = udp_telem_host
        self.udp_telem_port = udp_telem_port
        self.udp_cmd_port = udp_cmd_port
        self.udp_rate = udp_rate
        
    def connect_krpc(self):
        """Connect to kRPC server"""
        try:
            print("Connecting to kRPC...")
            self.krpc_conn = krpc.connect(name='MATLAB Bridge')
            self.vessel = self.krpc_conn.space_center.active_vessel
            print(f"Connected to vessel: {self.vessel.name}")
            
            # Set up useful streams for better performance
            self._setup_streams()
            return True
        except Exception as e:
            print(f"Failed to connect to kRPC: {e}")
            return False
    
    def _setup_streams(self):
        """Set up telemetry streams for efficient data access"""
        if not self.vessel:
            return
        
        conn = self.krpc_conn
        vessel = self.vessel
        
        # Get reference frame for surface-relative flight data (matches navball)
        ref_frame_surface = vessel.surface_reference_frame
        ref_frame_orbital = vessel.orbital_reference_frame
        
        # Surface Flight telemetry streams - use surface reference frame
        flight_surface = vessel.flight(ref_frame_surface)
        self.streams['altitude'] = conn.add_stream(getattr, flight_surface, 'mean_altitude')
        self.streams['speed'] = conn.add_stream(getattr, flight_surface, 'speed')
        self.streams['vertical_speed'] = conn.add_stream(getattr, flight_surface, 'vertical_speed')
        self.streams['heading'] = conn.add_stream(getattr, flight_surface, 'heading')
        self.streams['pitch'] = conn.add_stream(getattr, flight_surface, 'pitch')
        self.streams['roll'] = conn.add_stream(getattr, flight_surface, 'roll')
        
        # Orbital Flight telemetry streams - use orbital reference frame
        flight_orbital = vessel.flight(ref_frame_orbital)
        self.streams['orbital_speed'] = conn.add_stream(getattr, flight_orbital, 'speed')
        self.streams['orbital_vertical_speed'] = conn.add_stream(getattr, flight_orbital, 'vertical_speed')
        self.streams['orbital_heading'] = conn.add_stream(getattr, flight_orbital, 'heading')
        self.streams['orbital_pitch'] = conn.add_stream(getattr, flight_orbital, 'pitch')
        self.streams['orbital_roll'] = conn.add_stream(getattr, flight_orbital, 'roll')
        
        # Attitude streams - quaternion rotation (x, y, z, w)
        self.streams['rotation_surface'] = conn.add_stream(getattr, flight_surface, 'rotation')
        self.streams['rotation_orbital'] = conn.add_stream(getattr, flight_orbital, 'rotation')
        
        # Angular velocity streams (rad/s)
        self.streams['angular_velocity_surface'] = conn.add_stream(
            vessel.angular_velocity, ref_frame_surface)
        self.streams['angular_velocity_orbital'] = conn.add_stream(
            vessel.angular_velocity, ref_frame_orbital)
        
        # Orbital parameters
        orbit = vessel.orbit
        self.streams['apoapsis'] = conn.add_stream(getattr, orbit, 'apoapsis_altitude')
        self.streams['periapsis'] = conn.add_stream(getattr, orbit, 'periapsis_altitude')
        self.streams['time_to_apoapsis'] = conn.add_stream(getattr, orbit, 'time_to_apoapsis')
        
    def handle_command(self, command: str, args: Dict[str, Any]) -> Dict[str, Any]:
        """Process commands from MATLAB"""
        
        if not self.vessel:
            return {"status": "error", "message": "No active vessel"}
        
        try:
            # Telemetry commands
            if command == "get_telemetry":
                return self._get_telemetry()
            
            elif command == "get_telemetry_orbital":
                return self._get_telemetry_orbital()
            
            elif command == "get_state":
                return self._get_state()
            
            elif command == "get_attitude":
                return self._get_attitude()
            
            elif command == "get_attitude_orbital":
                return self._get_attitude_orbital()
            
            elif command == "get_telemetry_gnc":
                return self._get_telemetry_gnc()
            
            # Control commands
            elif command == "set_throttle":
                throttle = args.get('value', 0.0)
                self.vessel.control.throttle = float(throttle)
                return {"status": "ok", "data": {"throttle": throttle}}
            
            elif command == "set_pitch_yaw_roll":
                pitch = args.get('pitch', 0.0)
                yaw = args.get('yaw', 0.0)
                roll = args.get('roll', 0.0)
                self.vessel.control.pitch = float(pitch)
                self.vessel.control.yaw = float(yaw)
                self.vessel.control.roll = float(roll)
                return {"status": "ok", "data": {"pitch": pitch, "yaw": yaw, "roll": roll}}
            
            elif command == "activate_stage":
                self.vessel.control.activate_next_stage()
                return {"status": "ok", "data": {"message": "Stage activated"}}
            
            elif command == "set_sas":
                enabled = args.get('enabled', False)
                self.vessel.control.sas = bool(enabled)
                return {"status": "ok", "data": {"sas": enabled}}
            
            elif command == "set_rcs":
                enabled = args.get('enabled', False)
                self.vessel.control.rcs = bool(enabled)
                return {"status": "ok", "data": {"rcs": enabled}}
            
            elif command == "set_gear":
                extended = args.get('extended', False)
                self.vessel.control.gear = bool(extended)
                return {"status": "ok", "data": {"gear": extended}}
            
            elif command == "set_brakes":
                enabled = args.get('enabled', False)
                self.vessel.control.brakes = bool(enabled)
                return {"status": "ok", "data": {"brakes": enabled}}
            
            # Autopilot commands
            elif command == "autopilot_engage":
                self.vessel.auto_pilot.engage()
                return {"status": "ok", "data": {"message": "Autopilot engaged"}}
            
            elif command == "autopilot_disengage":
                self.vessel.auto_pilot.disengage()
                return {"status": "ok", "data": {"message": "Autopilot disengaged"}}
            
            elif command == "autopilot_target":
                pitch = args.get('pitch', 90.0)
                heading = args.get('heading', 90.0)
                roll = args.get('roll', 0.0)
                self.vessel.auto_pilot.target_pitch_and_heading(float(pitch), float(heading))
                self.vessel.auto_pilot.target_roll = float(roll)
                return {"status": "ok", "data": {"pitch": pitch, "heading": heading, "roll": roll}}
            
            # Information commands
            elif command == "get_vessel_info":
                return self._get_vessel_info()
            
            elif command == "ping":
                return {"status": "ok", "data": {"message": "pong", "timestamp": time.time()}}
            
            else:
                return {"status": "error", "message": f"Unknown command: {command}"}
                
        except Exception as e:
            return {"status": "error", "message": str(e)}
    
    def _get_telemetry(self) -> Dict[str, Any]:
        """Get current telemetry data (surface reference frame)"""
        data = {
            "altitude": self.streams['altitude'](),
            "speed": self.streams['speed'](),
            "vertical_speed": self.streams['vertical_speed'](),
            "heading": self.streams['heading'](),
            "pitch": self.streams['pitch'](),
            "roll": self.streams['roll'](),
            "apoapsis": self.streams['apoapsis'](),
            "periapsis": self.streams['periapsis'](),
            "time_to_apoapsis": self.streams['time_to_apoapsis'](),
            "timestamp": time.time()
        }
        return {"status": "ok", "data": data}
    
    def _get_telemetry_orbital(self) -> Dict[str, Any]:
        """Get current telemetry data (orbital reference frame)"""
        data = {
            "altitude": self.streams['altitude'](),
            "speed": self.streams['orbital_speed'](),
            "vertical_speed": self.streams['orbital_vertical_speed'](),
            "heading": self.streams['orbital_heading'](),
            "pitch": self.streams['orbital_pitch'](),
            "roll": self.streams['orbital_roll'](),
            "apoapsis": self.streams['apoapsis'](),
            "periapsis": self.streams['periapsis'](),
            "time_to_apoapsis": self.streams['time_to_apoapsis'](),
            "timestamp": time.time()
        }
        return {"status": "ok", "data": data}
    
    def _get_attitude(self) -> Dict[str, Any]:
        """Get vessel attitude: quaternion and angular velocity (surface reference frame)"""
        quat = self.streams['rotation_surface']()
        omega = self.streams['angular_velocity_surface']()
        data = {
            "quaternion": {"x": quat[0], "y": quat[1], "z": quat[2], "w": quat[3]},
            "angular_velocity": {"x": omega[0], "y": omega[1], "z": omega[2]},
            "timestamp": time.time()
        }
        return {"status": "ok", "data": data}
    
    def _get_attitude_orbital(self) -> Dict[str, Any]:
        """Get vessel attitude: quaternion and angular velocity (orbital reference frame)"""
        quat = self.streams['rotation_orbital']()
        omega = self.streams['angular_velocity_orbital']()
        data = {
            "quaternion": {"x": quat[0], "y": quat[1], "z": quat[2], "w": quat[3]},
            "angular_velocity": {"x": omega[0], "y": omega[1], "z": omega[2]},
            "timestamp": time.time()
        }
        return {"status": "ok", "data": data}
    
    def _get_state(self) -> Dict[str, Any]:
        """Get current control state"""
        ctrl = self.vessel.control
        data = {
            "throttle": ctrl.throttle,
            "pitch": ctrl.pitch,
            "yaw": ctrl.yaw,
            "roll": ctrl.roll,
            "sas": ctrl.sas,
            "rcs": ctrl.rcs,
            "gear": ctrl.gear,
            "brakes": ctrl.brakes,
            "timestamp": time.time()
        }
        return {"status": "ok", "data": data}
    
    def _get_vessel_info(self) -> Dict[str, Any]:
        """Get vessel information"""
        data = {
            "name": self.vessel.name,
            "type": str(self.vessel.type),
            "situation": str(self.vessel.situation),
            "mass": self.vessel.mass,
            "dry_mass": self.vessel.dry_mass,
            "crew_count": len(self.vessel.crew),
            "body": self.vessel.orbit.body.name
        }
        return {"status": "ok", "data": data}
    
    def _get_telemetry_gnc(self) -> Dict[str, Any]:
        """Get full GNC telemetry bundle (same data as UDP frame, via TCP)"""
        quat_s = self.streams['rotation_surface']()
        omega_s = self.streams['angular_velocity_surface']()
        quat_o = self.streams['rotation_orbital']()
        omega_o = self.streams['angular_velocity_orbital']()
        data = {
            "timestamp": time.time(),
            "altitude": self.streams['altitude'](),
            "surface_speed": self.streams['speed'](),
            "vertical_speed": self.streams['vertical_speed'](),
            "heading": self.streams['heading'](),
            "pitch": self.streams['pitch'](),
            "roll": self.streams['roll'](),
            "quat_surface": [quat_s[0], quat_s[1], quat_s[2], quat_s[3]],
            "omega_surface": [omega_s[0], omega_s[1], omega_s[2]],
            "apoapsis": self.streams['apoapsis'](),
            "periapsis": self.streams['periapsis'](),
            "time_to_apoapsis": self.streams['time_to_apoapsis'](),
            "orbital_speed": self.streams['orbital_speed'](),
            "orbital_vertical_speed": self.streams['orbital_vertical_speed'](),
            "orbital_heading": self.streams['orbital_heading'](),
            "orbital_pitch": self.streams['orbital_pitch'](),
            "orbital_roll": self.streams['orbital_roll'](),
            "quat_orbital": [quat_o[0], quat_o[1], quat_o[2], quat_o[3]],
            "omega_orbital": [omega_o[0], omega_o[1], omega_o[2]],
        }
        return {"status": "ok", "data": data}

    # ── UDP fast-path threads ────────────────────────────────────────

    def _udp_telemetry_loop(self):
        """Continuously pack and send GNC telemetry over UDP."""
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        dest = (self.udp_telem_host, self.udp_telem_port)
        seq = 0
        interval = 1.0 / self.udp_rate

        while self.running:
            try:
                t0 = time.perf_counter()

                quat_s = self.streams['rotation_surface']()
                omega_s = self.streams['angular_velocity_surface']()
                quat_o = self.streams['rotation_orbital']()
                omega_o = self.streams['angular_velocity_orbital']()

                frame = struct.pack(
                    UDP_TELEM_FMT,
                    UDP_TELEM_MAGIC, UDP_VERSION, 0, seq & 0xFFFFFFFF,
                    time.time(),
                    self.streams['altitude'](),
                    self.streams['speed'](),
                    self.streams['vertical_speed'](),
                    self.streams['heading'](),
                    self.streams['pitch'](),
                    self.streams['roll'](),
                    quat_s[0], quat_s[1], quat_s[2], quat_s[3],
                    omega_s[0], omega_s[1], omega_s[2],
                    self.streams['apoapsis'](),
                    self.streams['periapsis'](),
                    self.streams['time_to_apoapsis'](),
                    self.streams['orbital_speed'](),
                    self.streams['orbital_vertical_speed'](),
                    self.streams['orbital_heading'](),
                    self.streams['orbital_pitch'](),
                    self.streams['orbital_roll'](),
                    quat_o[0], quat_o[1], quat_o[2], quat_o[3],
                    omega_o[0], omega_o[1], omega_o[2],
                )

                sock.sendto(frame, dest)
                seq += 1

                elapsed = time.perf_counter() - t0
                sleep_time = interval - elapsed
                if sleep_time > 0:
                    time.sleep(sleep_time)

            except OSError:
                if not self.running:
                    break
                time.sleep(0.05)
            except Exception as e:
                if self.running:
                    print(f"UDP telemetry error: {e}")
                    time.sleep(0.1)

        sock.close()

    def _udp_command_loop(self):
        """Listen for incoming binary command frames over UDP."""
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind((self.host, self.udp_cmd_port))
        sock.settimeout(1.0)

        while self.running:
            try:
                data, addr = sock.recvfrom(256)

                if len(data) < UDP_CMD_SIZE:
                    continue

                magic, version, _, seq, throttle, pitch, yaw, roll = \
                    struct.unpack(UDP_CMD_FMT, data[:UDP_CMD_SIZE])

                if magic != UDP_CMD_MAGIC or version != UDP_VERSION:
                    continue

                self.vessel.control.throttle = max(0.0, min(1.0, throttle))
                self.vessel.control.pitch = max(-1.0, min(1.0, pitch))
                self.vessel.control.yaw = max(-1.0, min(1.0, yaw))
                self.vessel.control.roll = max(-1.0, min(1.0, roll))

            except socket.timeout:
                continue
            except OSError:
                if not self.running:
                    break
            except Exception as e:
                if self.running:
                    print(f"UDP command error: {e}")
                    time.sleep(0.1)

        sock.close()

    def handle_client(self, client_socket, address):
        """Handle individual client connection"""
        print(f"Client connected from {address}")
        
        try:
            buffer = ""
            while self.running:
                # Receive data
                data = client_socket.recv(4096).decode('utf-8')
                if not data:
                    break
                
                buffer += data
                
                # Process complete JSON messages (separated by newlines)
                while '\n' in buffer:
                    line, buffer = buffer.split('\n', 1)
                    if line.strip():
                        try:
                            request = json.loads(line)
                            command = request.get('command', '')
                            args = request.get('args', {})
                            
                            # Process command
                            response = self.handle_command(command, args)
                            
                            # Send response
                            response_str = json.dumps(response) + '\n'
                            client_socket.sendall(response_str.encode('utf-8'))
                            
                        except json.JSONDecodeError as e:
                            error_response = {"status": "error", "message": f"Invalid JSON: {e}"}
                            client_socket.sendall((json.dumps(error_response) + '\n').encode('utf-8'))
                        except Exception as e:
                            error_response = {"status": "error", "message": f"Error: {e}"}
                            client_socket.sendall((json.dumps(error_response) + '\n').encode('utf-8'))
        
        except ConnectionResetError:
            print(f"Client {address} disconnected unexpectedly")
        except Exception as e:
            print(f"Error handling client {address}: {e}")
        finally:
            client_socket.close()
            print(f"Client {address} disconnected")
    
    def start(self):
        """Start the bridge server"""
        # Connect to kRPC first
        if not self.connect_krpc():
            print("Failed to connect to kRPC. Make sure KSP is running with kRPC server started.")
            return
        
        # Start TCP server
        self.running = True
        server_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server_socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server_socket.bind((self.host, self.port))
        server_socket.listen(5)
        
        # Launch UDP fast-path threads
        threading.Thread(target=self._udp_telemetry_loop, daemon=True).start()
        threading.Thread(target=self._udp_command_loop, daemon=True).start()

        print(f"\n{'='*60}")
        print(f"kRPC-MATLAB/Simulink Bridge Server Running")
        print(f"{'='*60}")
        print(f"  Vessel : {self.vessel.name}")
        print(f"  TCP    : {self.host}:{self.port}  (JSON cmd/response)")
        print(f"  UDP TX : {self.udp_telem_host}:{self.udp_telem_port}  (telemetry @ {self.udp_rate} Hz)")
        print(f"  UDP RX : {self.host}:{self.udp_cmd_port}  (binary commands)")
        print(f"\nWaiting for MATLAB/Simulink connections...")
        print(f"Press Ctrl+C to stop\n")
        
        try:
            while self.running:
                server_socket.settimeout(1.0)
                try:
                    client_socket, address = server_socket.accept()
                    # Handle each client in a separate thread
                    client_thread = threading.Thread(
                        target=self.handle_client,
                        args=(client_socket, address),
                        daemon=True
                    )
                    client_thread.start()
                except socket.timeout:
                    continue
        except KeyboardInterrupt:
            print("\n\nShutting down...")
        finally:
            self.running = False
            server_socket.close()
            if self.krpc_conn:
                self.krpc_conn.close()
            print("Bridge server stopped")


def main():
    """Main entry point"""
    import argparse
    parser = argparse.ArgumentParser(description='kRPC-MATLAB/Simulink Bridge Server')
    parser.add_argument('--host', default='localhost')
    parser.add_argument('--port', type=int, default=5555, help='TCP JSON port')
    parser.add_argument('--udp-telem-host', default='localhost',
                        help='UDP telemetry destination host')
    parser.add_argument('--udp-telem-port', type=int, default=5556,
                        help='UDP telemetry destination port')
    parser.add_argument('--udp-cmd-port', type=int, default=5557,
                        help='UDP command listen port')
    parser.add_argument('--udp-rate', type=int, default=50,
                        help='UDP telemetry rate in Hz')
    args = parser.parse_args()

    bridge = KRPCBridge(
        host=args.host, port=args.port,
        udp_telem_host=args.udp_telem_host,
        udp_telem_port=args.udp_telem_port,
        udp_cmd_port=args.udp_cmd_port,
        udp_rate=args.udp_rate,
    )
    bridge.start()


if __name__ == "__main__":
    main()
