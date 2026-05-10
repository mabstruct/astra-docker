# Agent Navigation Guide (agend.md)

This file is a fast orientation guide for coding agents working in this repository.

## 1) What this repo is

- ROS 2 Humble workspace for ROSBot with camera + LiDAR + YOLO perception.
- Main concerns: robot container orchestration, ROS topic wiring, and operational diagnostics.

## 2) Where to look first

- `planning/README.md` - quick operational reference and start/stop procedures.
- `rosbot_config/compose.yaml` - runtime stack definition for robot services.
- `rosbot_config/.env` - critical serial/device and ROS env values.
- `src/yolo_ros/` - YOLO ROS packages (messages, launch files, nodes).
- `src/astra-docker/` - Astra camera container support.
- `reports/` - historical diagnostics and known issues/resolutions.

## 3) Source code map

- `src/yolo_ros/yolo_msgs/` - custom ROS interfaces (`Detection`, `DetectionArray`, services).
- `src/yolo_ros/yolo_bringup/launch/` - orchestration launch files for YOLO pipeline.
- `src/yolo_ros/yolo_ros/yolo_ros/` - Python runtime nodes (`yolo_node.py`, tracking, debug, 3D).
- `src/astra-docker/husarion_utils/` - camera launch helpers and health checks.

## 4) Docker and deployment map

- Robot compose stack (from `rosbot_config/compose.yaml`):
  - `microros`
  - `rosbot`
  - `astra`
  - `rplidar`
  - `yolo_ros`
- LiDAR requires host mapping via `LIDAR_SERIAL` (`rosbot_config/.env`).
- YOLO service consumes camera topic `/camera/color/image_raw` in this deployment.

## 5) SSH + remote execution convention

- Preferred host alias: `rosbot-ai` (key-based auth).
- Typical user is `rosbot`; configured identity key is usually `~/.ssh/rosbot_ai_agent`.
- Many scripts support `ROSBOT_TARGET=rosbot-ai` (preferred) or `ROSBOT_HOST`/`ROSBOT_USER`.

## 6) Repeatable robot start sequence

```bash
ssh rosbot-ai
cd ~/husarion_ws
export LIDAR_SERIAL=/dev/ttyUSB0
docker compose up -d microros rosbot rplidar
docker exec rplidar bash -lc 'source /opt/ros/humble/setup.bash && timeout 15 ros2 topic hz /scan --window 10'
```

Expected: `/scan` publishes around ~10-12 Hz.

If LiDAR service is up but no scan:

```bash
docker compose down rplidar
LIDAR_SERIAL=/dev/ttyUSB0 docker compose up -d rplidar
docker logs rplidar --tail 80
```

## 7) Repeatable robot stop sequence

```bash
ssh rosbot-ai
cd ~/husarion_ws
docker compose down
docker ps --format 'table {{.Names}}\t{{.Status}}'
```

## 8) Fast debugging checks

- Containers: `docker ps -a`
- LiDAR stream: `docker exec rplidar bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic hz /scan --window 5'`
- Camera topic: `docker exec astra bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic list | grep camera'`
- YOLO topic: `docker exec yolo_ros bash -lc 'source /opt/ros/humble/setup.bash && ros2 topic list | grep yolo'`

## 9) Agent guardrails

- Do not commit generated build artifacts (`build/`, `install/`, `log/`) unless explicitly requested.
- Prefer small, targeted edits and preserve existing deployment conventions.
- For robot runtime changes, update docs in `planning/README.md` and note operational impact.
- When uncertain about runtime state, verify with remote commands before changing code.
