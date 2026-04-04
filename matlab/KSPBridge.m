classdef KSPBridge < handle
    % KSPBridge - MATLAB client for kRPC-MATLAB Bridge
    %
    % This class provides a MATLAB interface to communicate with KSP via
    % the Python bridge server.
    %
    % TCP (JSON) is used for infrequent commands and debugging.
    % UDP (binary) is used for high-rate GNC telemetry and control.
    %
    % Usage:
    %   bridge = KSPBridge('localhost', 5555);
    %   bridge.connect();          % TCP for commands
    %   bridge.connectUDP();       % UDP for 50 Hz telemetry loop
    %   telemetry = bridge.readTelemetryUDP();
    %   bridge.sendCommandUDP(0.5, 0, 0, 0);  % throttle, pitch, yaw, roll
    %   bridge.disconnect();
    
    properties (Access = private)
        tcpClient
        host
        port
        connected
        % UDP fast-path
        udpSocket           % udpport object
        udpTelemPort        % Local port for receiving telemetry (default 5556)
        udpCmdPort          % Remote port for sending commands  (default 5557)
        udpConnected
    end
    
    properties (Constant, Access = private)
        % Must match the Python bridge constants
        UDP_TELEM_MAGIC = uint16(hex2dec('4B53'))
        UDP_CMD_MAGIC   = uint16(hex2dec('4D43'))
        UDP_VERSION     = uint8(1)
        UDP_TELEM_SIZE  = 240    % 8 header + 29*8 doubles
        UDP_CMD_SIZE    = 40     % 8 header + 4*8 doubles
    end
    
    methods
        function obj = KSPBridge(host, port)
            % Constructor
            % Args:
            %   host - Bridge server hostname (default: 'localhost')
            %   port - Bridge server port (default: 5555)
            
            if nargin < 1
                host = 'localhost';
            end
            if nargin < 2
                port = 5555;
            end
            
            obj.host = host;
            obj.port = port;
            obj.connected = false;
            obj.udpConnected = false;
        end
        
        function connect(obj)
            % Connect to the bridge server
            
            try
                obj.tcpClient = tcpclient(obj.host, obj.port);
                configureTerminator(obj.tcpClient, "LF");
                obj.connected = true;
                
                % Test connection with ping
                response = obj.sendCommand('ping', struct());
                if strcmp(response.status, 'ok')
                    fprintf('Connected to KSP Bridge at %s:%d\n', obj.host, obj.port);
                else
                    error('Connection test failed');
                end
            catch e
                error('Failed to connect to bridge: %s', e.message);
            end
        end
        
        function disconnect(obj)
            % Disconnect from the bridge server
            
            if obj.connected && ~isempty(obj.tcpClient)
                clear obj.tcpClient;
                obj.connected = false;
                fprintf('Disconnected from KSP Bridge\n');
            end
        end
        
        function response = sendCommand(obj, command, args)
            % Send a command to the bridge and receive response
            % Args:
            %   command - Command string
            %   args - Struct of arguments
            % Returns:
            %   response - Struct with 'status' and 'data' or 'message'
            
            if ~obj.connected
                error('Not connected to bridge. Call connect() first.');
            end
            
            % Create request
            request = struct('command', command, 'args', args);
            requestJson = jsonencode(request);
            
            % Send request
            writeline(obj.tcpClient, requestJson);
            
            % Receive response
            responseJson = readline(obj.tcpClient);
            response = jsondecode(responseJson);
            
            % Check for errors
            if strcmp(response.status, 'error')
                error('Bridge error: %s', response.message);
            end
        end
        
        %% Telemetry Methods
        
        function telemetry = getTelemetry(obj)
            % Get current telemetry data (surface reference frame)
            % Returns:
            %   telemetry - Struct with flight telemetry
            
            response = obj.sendCommand('get_telemetry', struct());
            telemetry = response.data;
        end
        
        function telemetry = getOrbitalTelemetry(obj)
            % Get current telemetry data (orbital reference frame)
            % Returns:
            %   telemetry - Struct with flight telemetry in orbital reference
            
            response = obj.sendCommand('get_telemetry_orbital', struct());
            telemetry = response.data;
        end
        
        function state = getState(obj)
            % Get current control state
            % Returns:
            %   state - Struct with control states
            
            response = obj.sendCommand('get_state', struct());
            state = response.data;
        end
        
        function info = getVesselInfo(obj)
            % Get vessel information
            % Returns:
            %   info - Struct with vessel info
            
            response = obj.sendCommand('get_vessel_info', struct());
            info = response.data;
        end
        
        function attitude = getAttitude(obj)
            % Get vessel attitude in surface reference frame
            % Returns:
            %   attitude - Struct with fields:
            %     quaternion - Struct with x, y, z, w components
            %     angular_velocity - Struct with x, y, z components (rad/s)
            %     timestamp - Server timestamp
            
            response = obj.sendCommand('get_attitude', struct());
            attitude = response.data;
        end
        
        function attitude = getOrbitalAttitude(obj)
            % Get vessel attitude in orbital reference frame
            % Returns:
            %   attitude - Struct with fields:
            %     quaternion - Struct with x, y, z, w components
            %     angular_velocity - Struct with x, y, z components (rad/s)
            %     timestamp - Server timestamp
            
            response = obj.sendCommand('get_attitude_orbital', struct());
            attitude = response.data;
        end
        
        %% Control Methods
        
        function setThrottle(obj, value)
            % Set throttle (0.0 to 1.0)
            
            args = struct('value', value);
            obj.sendCommand('set_throttle', args);
        end
        
        function setPitchYawRoll(obj, pitch, yaw, roll)
            % Set pitch, yaw, and roll controls (-1.0 to 1.0)
            
            args = struct('pitch', pitch, 'yaw', yaw, 'roll', roll);
            obj.sendCommand('set_pitch_yaw_roll', args);
        end
        
        function activateStage(obj)
            % Activate next stage
            
            obj.sendCommand('activate_stage', struct());
        end
        
        function setSAS(obj, enabled)
            % Enable/disable SAS
            
            args = struct('enabled', enabled);
            obj.sendCommand('set_sas', args);
        end
        
        function setRCS(obj, enabled)
            % Enable/disable RCS
            
            args = struct('enabled', enabled);
            obj.sendCommand('set_rcs', args);
        end
        
        function setGear(obj, extended)
            % Extend/retract landing gear
            
            args = struct('extended', extended);
            obj.sendCommand('set_gear', args);
        end
        
        function setBrakes(obj, enabled)
            % Enable/disable brakes
            
            args = struct('enabled', enabled);
            obj.sendCommand('set_brakes', args);
        end
        
        %% Autopilot Methods
        
        function autopilotEngage(obj)
            % Engage autopilot
            
            obj.sendCommand('autopilot_engage', struct());
        end
        
        function autopilotDisengage(obj)
            % Disengage autopilot
            
            obj.sendCommand('autopilot_disengage', struct());
        end
        
        function autopilotTarget(obj, pitch, heading, roll)
            % Set autopilot target orientation
            % Args:
            %   pitch - Target pitch (0-90 degrees, 90 = straight up)
            %   heading - Target heading (0-360 degrees, 90 = east)
            %   roll - Target roll (optional, default 0)
            
            if nargin < 4
                roll = 0;
            end
            
            args = struct('pitch', pitch, 'heading', heading, 'roll', roll);
            obj.sendCommand('autopilot_target', args);
        end
        
        %% UDP Fast-Path Methods
        
        function connectUDP(obj, telemPort, cmdPort)
            % Open the UDP fast-path for high-rate telemetry & commands
            % Args:
            %   telemPort - Local port to receive telemetry (default: 5556)
            %   cmdPort   - Remote port to send commands   (default: 5557)
            
            if nargin < 2, telemPort = 5556; end
            if nargin < 3, cmdPort   = 5557; end
            
            obj.udpTelemPort = telemPort;
            obj.udpCmdPort   = cmdPort;
            
            obj.udpSocket = udpport("datagram", "LocalPort", telemPort);
            obj.udpConnected = true;
            fprintf('UDP fast-path: telemetry on port %d, commands to port %d\n', ...
                telemPort, cmdPort);
        end
        
        function disconnectUDP(obj)
            % Close the UDP fast-path
            
            if obj.udpConnected && ~isempty(obj.udpSocket)
                delete(obj.udpSocket);
                obj.udpSocket = [];
                obj.udpConnected = false;
                fprintf('UDP fast-path disconnected\n');
            end
        end
        
        function telemetry = readTelemetryUDP(obj)
            % Read the latest GNC telemetry frame from the UDP fast-path.
            % Drains the receive buffer and returns only the newest valid
            % frame.  Returns [] if no data is available.
            %
            % Returns:
            %   telemetry - Struct with fields:
            %     sequence, timestamp,
            %     altitude, surface_speed, vertical_speed,
            %     heading, pitch, roll,
            %     quat_surface (4x1), omega_surface (3x1),
            %     apoapsis, periapsis, time_to_apoapsis,
            %     orbital_speed, orbital_vertical_speed,
            %     orbital_heading, orbital_pitch, orbital_roll,
            %     quat_orbital (4x1), omega_orbital (3x1)
            
            if ~obj.udpConnected
                error('UDP not connected. Call connectUDP() first.');
            end
            
            telemetry = [];
            n = obj.udpSocket.NumDatagramsAvailable;
            if n == 0
                return;
            end
            
            % Read all queued datagrams, keep the newest valid one
            dgs = read(obj.udpSocket, n, "datagram");
            for k = n:-1:1
                raw = uint8(dgs(k).Data);
                if numel(raw) < obj.UDP_TELEM_SIZE
                    continue;
                end
                magic = typecast(raw(1:2), 'uint16');
                if magic ~= obj.UDP_TELEM_MAGIC
                    continue;
                end
                
                seq = typecast(raw(5:8), 'uint32');
                d   = typecast(raw(9:obj.UDP_TELEM_SIZE), 'double');  % 29 doubles
                
                telemetry = struct( ...
                    'sequence',              seq, ...
                    'timestamp',             d(1), ...
                    'altitude',              d(2), ...
                    'surface_speed',         d(3), ...
                    'vertical_speed',        d(4), ...
                    'heading',               d(5), ...
                    'pitch',                 d(6), ...
                    'roll',                  d(7), ...
                    'quat_surface',          d(8:11), ...
                    'omega_surface',         d(12:14), ...
                    'apoapsis',              d(15), ...
                    'periapsis',             d(16), ...
                    'time_to_apoapsis',      d(17), ...
                    'orbital_speed',         d(18), ...
                    'orbital_vertical_speed',d(19), ...
                    'orbital_heading',       d(20), ...
                    'orbital_pitch',         d(21), ...
                    'orbital_roll',          d(22), ...
                    'quat_orbital',          d(23:26), ...
                    'omega_orbital',         d(27:29) ...
                );
                return;
            end
        end
        
        function sendCommandUDP(obj, throttle, pitch, yaw, roll)
            % Send a binary command frame over the UDP fast-path.
            % Args:
            %   throttle - Throttle value  (0.0 to 1.0)
            %   pitch    - Pitch input    (-1.0 to 1.0)
            %   yaw      - Yaw input      (-1.0 to 1.0)
            %   roll     - Roll input     (-1.0 to 1.0)
            
            if ~obj.udpConnected
                error('UDP not connected. Call connectUDP() first.');
            end
            
            header = [ ...
                typecast(obj.UDP_CMD_MAGIC, 'uint8'), ...
                obj.UDP_VERSION, ...
                uint8(0), ...
                typecast(uint32(0), 'uint8') ...
            ];
            body = typecast([double(throttle), double(pitch), ...
                             double(yaw), double(roll)], 'uint8');
            
            write(obj.udpSocket, uint8([header, body]), "uint8", ...
                  obj.host, obj.udpCmdPort);
        end
    end
    
    methods (Access = private)
        function delete(obj)
            % Destructor - ensure connections are closed
            obj.disconnectUDP();
            obj.disconnect();
        end
    end
end
