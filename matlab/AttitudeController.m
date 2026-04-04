%% Attitude Controller Class
classdef AttitudeController < handle
    properties
        %persistent data
        pitch_err_prev = []   % previous body-frame pitch error
        yaw_err_prev   = []   % previous body-frame yaw error
        t_prev         = []
    end
    methods
        function [pitch_cmd, yaw_cmd] = vertical_hold(obj, pitch_now, roll_now, t_now, Kp, Kd)
            % 2-axis PD vertical hold controller
            % Decomposes tilt error into body-frame pitch and yaw,
            % then applies independent PD control on each axis so both
            % axes get proper derivative damping.
            %
            % Inputs:
            %   pitch_now - surface pitch angle (deg, 90 = vertical)
            %   roll_now  - surface roll angle (deg)
            %   t_now     - current time (s)
            %   Kp, Kd    - proportional and derivative gains
            %
            % Outputs:
            %   pitch_cmd - pitch gimbal command (deg)
            %   yaw_cmd   - yaw gimbal command (deg)

            % Tilt error from vertical (positive when tilted away)
            tilt_error = 90 - pitch_now;

            % Decompose tilt into body-frame pitch and yaw errors
            roll_rad = deg2rad(roll_now);
            pitch_err =  tilt_error * cos(roll_rad);
            yaw_err   = -tilt_error * sin(roll_rad);

            % Compute per-axis derivatives
            if isempty(obj.t_prev)
                pitch_rate_err = 0;
                yaw_rate_err   = 0;
            else
                dt = t_now - obj.t_prev;
                pitch_rate_err = (pitch_err - obj.pitch_err_prev) / dt;
                yaw_rate_err   = (yaw_err   - obj.yaw_err_prev)   / dt;
            end

            % Independent PD on each body-frame axis
            pitch_cmd = Kp * pitch_err + Kd * pitch_rate_err;
            yaw_cmd   = Kp * yaw_err   + Kd * yaw_rate_err;

            % Save state
            obj.pitch_err_prev = pitch_err;
            obj.yaw_err_prev   = yaw_err;
            obj.t_prev         = t_now;
        end

        function reset(obj)
            obj.pitch_err_prev = [];
            obj.yaw_err_prev   = [];
            obj.t_prev         = [];
        end

        % pitch hold
        % full attitude hold
    end
end