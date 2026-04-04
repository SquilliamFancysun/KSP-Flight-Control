classdef NavBallDisplay < matlab.System
    % NavBallDisplay  KSP-style navigation ball (artificial horizon).
    %   Displays pitch, roll, and heading in a circular instrument that
    %   mimics the KSP nav ball.  Designed to be used as a Simulink
    %   MATLAB System block sink (3 inputs, 0 outputs).
    %
    %   Inputs
    %     pitch   – nose-up angle in degrees (positive = up)
    %     roll    – bank angle in degrees (positive = right wing down)
    %     heading – compass heading in degrees [0, 360)

    % ----- Tuneable parameters -----
    properties (Nontunable)
        UpdateDivisor (1,1) double {mustBePositive, mustBeInteger} = 5
        % UpdateDivisor  Render every N-th step (default 5 → 10 Hz at 50 Hz sim)
    end

    % ----- Internal graphics handles (hidden) -----
    properties (Access = private)
        Fig
        Ax
        SkyPatch
        GndPatch
        PitchLines       % array of line handles for the pitch ladder
        PitchLabels      % array of text handles
        RollPointer
        HdgText
        AircraftSymbol   % fixed reference crosshair
        RollTicks        % tick marks on outer ring
        StepCount (1,1) double = 0
        BallRadius (1,1) double = 1
    end

    % =====================================================================
    methods (Static, Access = protected)
        function simMode = getSimulateUsingImpl
            %getSimulateUsingImpl  Force interpreted execution (no codegen).
            simMode = 'Interpreted execution';
        end
    end

    % =====================================================================
    methods (Access = protected)
    % =====================================================================

        function setupImpl(obj)
            %setupImpl  Create the nav ball figure and all graphic objects.

            R = obj.BallRadius;

            % --- figure & axes ---
            obj.Fig = figure('Name', 'KSP Nav Ball', ...
                'NumberTitle', 'off', ...
                'MenuBar', 'none', ...
                'Color', [0.15 0.15 0.15], ...
                'Position', [100 100 420 460], ...
                'CloseRequestFcn', 'set(gcf,''Visible'',''off'')');
            obj.Ax = axes('Parent', obj.Fig, ...
                'Position', [0.05 0.10 0.90 0.85], ...
                'Color', [0.15 0.15 0.15], ...
                'XColor', 'none', 'YColor', 'none', ...
                'DataAspectRatio', [1 1 1], ...
                'XLim', [-1.35 1.35]*R, 'YLim', [-1.35 1.35]*R, ...
                'NextPlot', 'add');
            axis(obj.Ax, 'off');

            % --- outer bezel ring ---
            th = linspace(0, 2*pi, 200);
            plot(obj.Ax, R*cos(th), R*sin(th), ...
                'Color', [0.7 0.7 0.7], 'LineWidth', 2);

            % --- sky & ground half-disc patches (will be rotated/shifted) ---
            % Build a large rectangle pair; clipping to the circle is done
            % with a mask patch drawn on top later.
            big = 3*R;  % oversized so pitch shift never uncovers gaps
            obj.SkyPatch = patch(obj.Ax, ...
                [-big big big -big], [0 0 big big], ...
                [0.30 0.60 0.95], 'EdgeColor', 'none');
            obj.GndPatch = patch(obj.Ax, ...
                [-big big big -big], [-big -big 0 0], ...
                [0.55 0.35 0.15], 'EdgeColor', 'none');

            % Horizon line
            plot(obj.Ax, [-big big], [0 0], 'w', 'LineWidth', 1.5, ...
                'Tag', 'horizonLine', 'Parent', obj.Ax);
            % (the horizon line is baked into the sky/ground group)

            % --- pitch ladder lines ---
            ladderAngles = [-30 -20 -10 -5 5 10 20 30];
            nL = numel(ladderAngles);
            obj.PitchLines  = gobjects(nL, 1);
            obj.PitchLabels = gobjects(nL*2, 1);
            for k = 1:nL
                a = ladderAngles(k);
                yNorm = a / 90 * R;  % will be shifted by actual pitch
                halfW = 0.25 * R;
                if mod(a, 10) == 0
                    halfW = 0.35 * R;
                end
                obj.PitchLines(k) = line(obj.Ax, ...
                    [-halfW halfW], [yNorm yNorm], ...
                    'Color', 'w', 'LineWidth', 1);
                obj.PitchLabels(2*k-1) = text(obj.Ax, ...
                    -halfW - 0.08*R, yNorm, num2str(a), ...
                    'Color', 'w', 'FontSize', 7, ...
                    'HorizontalAlignment', 'right', ...
                    'VerticalAlignment', 'middle');
                obj.PitchLabels(2*k) = text(obj.Ax, ...
                    halfW + 0.08*R, yNorm, num2str(a), ...
                    'Color', 'w', 'FontSize', 7, ...
                    'HorizontalAlignment', 'left', ...
                    'VerticalAlignment', 'middle');
            end

            % --- group all moving elements for rotation ---
            % (we'll transform programmatically in stepImpl using
            %  hgtransform for pitch+roll rotation)
            obj.SkyPatch.UserData   = 'ball';
            obj.GndPatch.UserData   = 'ball';
            for k = 1:nL
                obj.PitchLines(k).UserData = 'ball';
                obj.PitchLabels(2*k-1).UserData = 'ball';
                obj.PitchLabels(2*k).UserData = 'ball';
            end
            % Find the horizon line we just plotted
            hLine = findobj(obj.Ax, 'Tag', 'horizonLine');
            if ~isempty(hLine)
                hLine.UserData = 'ball';
            end

            % --- circular mask to clip the ball ---
            % Draw a large frame with a circular hole
            outerX = [-1.5 1.5 1.5 -1.5 -1.5]*R;
            outerY = [-1.5 -1.5 1.5 1.5 -1.5]*R;
            thc = linspace(0, 2*pi, 200);
            holeX = R * cos(thc);
            holeY = R * sin(thc);
            maskX = [outerX NaN fliplr(holeX)];
            maskY = [outerY NaN fliplr(holeY)];
            patch(obj.Ax, maskX, maskY, [0.15 0.15 0.15], ...
                'EdgeColor', 'none', 'HandleVisibility', 'off');

            % Re-draw bezel on top of mask
            plot(obj.Ax, R*cos(th), R*sin(th), ...
                'Color', [0.7 0.7 0.7], 'LineWidth', 2.5);

            % --- roll indicator ticks on outer ring ---
            rollAngles = [-60 -45 -30 -20 -10 0 10 20 30 45 60];
            obj.RollTicks = gobjects(numel(rollAngles), 1);
            for k = 1:numel(rollAngles)
                a = deg2rad(rollAngles(k) + 90);  % 0° roll at top
                r1 = R * 1.00;
                r2 = R * 1.10;
                if rollAngles(k) == 0
                    % Triangle pointer for zero roll
                    triR = 0.08 * R;
                    cx = R * cos(a);
                    cy = R * sin(a);
                    aL = a + 0.06;
                    aR = a - 0.06;
                    obj.RollTicks(k) = patch(obj.Ax, ...
                        [cx (R+triR)*cos(aL) (R+triR)*cos(aR)], ...
                        [cy (R+triR)*sin(aL) (R+triR)*sin(aR)], ...
                        'y', 'EdgeColor', 'y');
                else
                    obj.RollTicks(k) = line(obj.Ax, ...
                        [r1*cos(a) r2*cos(a)], ...
                        [r1*sin(a) r2*sin(a)], ...
                        'Color', 'w', 'LineWidth', 1.5);
                end
            end

            % --- roll pointer (moves with vehicle roll) ---
            triBase = 0.07 * R;
            obj.RollPointer = patch(obj.Ax, ...
                [0 -triBase triBase], ...
                [R*0.88 R*0.78 R*0.78], ...
                'y', 'EdgeColor', 'y', 'LineWidth', 1);

            % --- fixed aircraft symbol (centre crosshair) ---
            wingW = 0.30 * R;
            obj.AircraftSymbol = gobjects(3,1);
            obj.AircraftSymbol(1) = line(obj.Ax, ...
                [-wingW -0.05*R], [0 0], ...
                'Color', 'y', 'LineWidth', 2.5);
            obj.AircraftSymbol(2) = line(obj.Ax, ...
                [0.05*R wingW], [0 0], ...
                'Color', 'y', 'LineWidth', 2.5);
            obj.AircraftSymbol(3) = plot(obj.Ax, 0, 0, ...
                'o', 'MarkerSize', 5, ...
                'MarkerEdgeColor', 'y', 'MarkerFaceColor', 'y');

            % --- heading text below the ball ---
            obj.HdgText = text(obj.Ax, 0, -R*1.22, 'HDG 000°', ...
                'Color', 'w', 'FontSize', 12, 'FontWeight', 'bold', ...
                'HorizontalAlignment', 'center');

            obj.StepCount = 0;
            drawnow;
        end

        % -----------------------------------------------------------------
        function stepImpl(obj, pitch, roll, heading)
            %stepImpl  Update nav ball graphics each simulation step.

            obj.StepCount = obj.StepCount + 1;
            if mod(obj.StepCount, obj.UpdateDivisor) ~= 0
                return
            end

            if ~isvalid(obj.Fig) || ~strcmp(obj.Fig.Visible, 'on')
                if isvalid(obj.Fig)
                    obj.Fig.Visible = 'on';
                else
                    return
                end
            end

            R = obj.BallRadius;

            % Clamp pitch for display
            pitchD = max(-90, min(90, double(pitch)));
            rollD  = double(roll);
            hdgD   = mod(double(heading), 360);

            % Pitch offset (fraction of radius)
            pitchShift = (pitchD / 90) * R;

            % Roll rotation matrix (2-D)
            rollR = deg2rad(-rollD);
            cosR = cos(rollR);
            sinR = sin(rollR);

            % --- update sky/ground patches ---
            big = 3 * R;
            % Sky rectangle (unrotated is above y=0)
            skyX0 = [-big big big -big];
            skyY0 = [0 0 big big] + pitchShift;
            gndX0 = [-big big big -big];
            gndY0 = [-big -big 0 0] + pitchShift;

            % Rotate
            obj.SkyPatch.XData = cosR*skyX0 - sinR*skyY0;
            obj.SkyPatch.YData = sinR*skyX0 + cosR*skyY0;
            obj.GndPatch.XData = cosR*gndX0 - sinR*gndY0;
            obj.GndPatch.YData = sinR*gndX0 + cosR*gndY0;

            % --- update horizon line ---
            hLine = findobj(obj.Ax, 'Tag', 'horizonLine');
            if ~isempty(hLine)
                hx0 = [-big big];
                hy0 = [pitchShift pitchShift];
                hLine.XData = cosR*hx0 - sinR*hy0;
                hLine.YData = sinR*hx0 + cosR*hy0;
            end

            % --- update pitch ladder ---
            ladderAngles = [-30 -20 -10 -5 5 10 20 30];
            for k = 1:numel(ladderAngles)
                a = ladderAngles(k);
                yNorm = (a / 90) * R + pitchShift;
                halfW = 0.25 * R;
                if mod(a, 10) == 0
                    halfW = 0.35 * R;
                end
                lx0 = [-halfW halfW];
                ly0 = [yNorm yNorm];
                obj.PitchLines(k).XData = cosR*lx0 - sinR*ly0;
                obj.PitchLines(k).YData = sinR*lx0 + cosR*ly0;

                % Left label
                tx = -halfW - 0.08*R;
                ty = yNorm;
                obj.PitchLabels(2*k-1).Position = ...
                    [cosR*tx - sinR*ty, sinR*tx + cosR*ty, 0];
                % Right label
                tx = halfW + 0.08*R;
                obj.PitchLabels(2*k).Position = ...
                    [cosR*tx - sinR*ty, sinR*tx + cosR*ty, 0];
            end

            % --- update roll pointer (rotates with roll) ---
            triBase = 0.07 * R;
            px0 = [0 -triBase triBase];
            py0 = [R*0.88 R*0.78 R*0.78];
            obj.RollPointer.XData = cosR*px0 - sinR*py0;
            obj.RollPointer.YData = sinR*px0 + cosR*py0;

            % --- update heading text ---
            obj.HdgText.String = sprintf('HDG %03.0f°', hdgD);

            drawnow limitrate;
        end

        % -----------------------------------------------------------------
        function releaseImpl(obj)
            if isvalid(obj.Fig)
                delete(obj.Fig);
            end
        end

        % -----------------------------------------------------------------
        function num = getNumInputsImpl(~)
            num = 3;   % pitch, roll, heading
        end

        function num = getNumOutputsImpl(~)
            num = 0;   % pure display sink
        end

        % -----------------------------------------------------------------
        function [n1, n2, n3] = getInputNamesImpl(~)
            n1 = 'pitch';
            n2 = 'roll';
            n3 = 'heading';
        end

        % -----------------------------------------------------------------
        function flag = isInputSizeLockedImpl(~, ~)
            flag = true;
        end

        function flag = isInputComplexityLockedImpl(~, ~)
            flag = true;
        end

        % -----------------------------------------------------------------
        function validateInputsImpl(~, pitch, roll, heading) %#ok<INUSD>
            % All inputs must be scalar double
        end

    end  % methods (Access = protected)
end
