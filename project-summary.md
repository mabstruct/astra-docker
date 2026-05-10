# ROSBot YOLO Workspace - Project Summary

## 1) Project Description

This repository is a ROS 2 workspace focused on running a **robot perception stack** on a Husarion ROSBot platform. The target system combines:

- robot base control (`rosbot`),
- micro-ROS bridge (`microros`),
- Astra/Orbbec RGB-D camera input (`astra`),
- RPLIDAR scanning (`rplidar`),
- YOLO-based vision inference (`yolo_ros`).

The intended end-to-end perception pipeline is:

`Astra camera image -> YOLO inference -> /yolo/detections topic`

with optional 3D detection generation using depth images and camera calibration data.

The workspace also includes deployment and diagnostics material for remote operation over SSH on a robot target (`rosbot-ai`).

## 2) What Is In This Repository

### Core directories

- `src/yolo_ros/`: Upstream ROS 2 YOLO packages (messages, runtime nodes, bringup launch files).
- `src/yolo_cpu/`: Custom Dockerfile for CPU-only YOLO runtime on ROSBot-class hardware.
- `src/astra-docker/`: Camera container support and launch integration for Astra devices.
- `rosbot_config/`: Docker Compose deployment for robot runtime services.
- `rosmac_config/`: Development machine ROS networking setup.
- `planning/`: Operational runbook and phased delivery plan.
- `reports/`: Diagnostic reports and troubleshooting outcomes.
- `scripts/`: Automation scripts (currently includes remote RPLIDAR diagnostics).

### Functional architecture

- `yolo_msgs`: Custom ROS interfaces (messages and service for detections/classes).
- `yolo_ros`: Python lifecycle nodes (`yolo_node`, `tracking_node`, `detect_3d_node`, `debug_node`).
- `yolo_bringup`: Launch orchestration for multiple YOLO model families and operating modes.

## 3) Project Technology Stack

### Robotics and middleware

- **ROS 2 Humble** (primary distro in deployment and container images).
- **rclpy** lifecycle nodes for perception services.
- **DDS middleware**:
  - robot stack uses `rmw_fastrtps_cpp`,
  - development machine setup includes `rmw_cyclonedds_cpp` with explicit peer config.

### AI/vision and data processing

- **Ultralytics YOLO** (`ultralytics==8.3.168`) for detection, tracking, segmentation, pose, OBB.
- **PyTorch CPU builds** (custom image pins torch/torchvision/torchaudio CPU variants).
- **OpenCV / cv_bridge** for ROS image conversion and preprocessing.
- **NumPy** (requires careful ABI/version management due to cv_bridge compatibility).

### ROS packages and interfaces

- `yolo_msgs` (ament_cmake + rosidl interfaces):
  - custom messages: `Detection`, `DetectionArray`, `BoundingBox2D/3D`, keypoints, masks,
  - service: `SetClasses.srv`.
- `yolo_ros` (ament_python): runtime inference and post-processing nodes.
- `yolo_bringup` (ament_cmake): launch files for YOLOv5/v8/v9/v10/v11/v12, YOLO-World, YOLOE.

### Containerization and deployment

- **Docker Compose** orchestrates robot services (`microros`, `rosbot`, `astra`, `rplidar`, `yolo_ros`).
- **Husarion container images** for robot subsystems.
- **Custom local image**: `yolo_ros_cpu:local` for CPU-only YOLO deployment.

### Tooling and operations

- `colcon` build workflow for ROS workspace builds.
- Bash-based remote diagnostics and automation (`scripts/rplidar_diagnose.sh`).
- Planning and status documentation tracked in markdown runbooks and reports.

## 4) Current Project Status

## Overall maturity

The project is in an **integration and stabilization phase** rather than an initial build phase. The workspace structure, container topology, and diagnostics process are in place, but one critical perception component remains blocked.

## Working/validated components

- Robot core stack architecture is defined and repeatable through `rosbot_config/compose.yaml`.
- Camera and LiDAR services are integrated into the compose stack.
- RPLIDAR issue was diagnosed and resolved in reports:
  - scan topic publication restored,
  - measured scan rate around 12 Hz,
  - remote diagnostic script operational.
- YOLO ROS codebase and launch orchestration are present and structured for production usage.

## Critical blocker

- **YOLO detection pipeline is currently non-operational in the robot container runtime**.
- Diagnostic reports identify a consistent root cause:
  - NumPy 2.x runtime in YOLO container,
  - `cv_bridge` ABI expectations tied to NumPy 1.x,
  - resulting failure on first image callback (`_ARRAY_API`/segfault path).

This blocks `/yolo/detections` publication in the deployed stack.

## Operational health snapshot

- Infrastructure/automation: **good** (SSH workflow, diagnostics, reports).
- LiDAR subsystem: **resolved and operational**.
- Camera subsystem: **publishing topics**.
- YOLO subsystem: **configured but failing at runtime due to dependency mismatch**.

## Delivery stage assessment

- **Completed**: baseline architecture, container orchestration, diagnostics framework, LiDAR remediation.
- **In progress**: YOLO container compatibility remediation and end-to-end perception validation.
- **Pending**: full integration sign-off (stable detections > 1 Hz under resource constraints), performance tuning, and optional fallback architecture finalization.

## 5) Recommended Immediate Priorities (Status-Driven)

1. Rebuild or validate YOLO runtime with pinned `numpy<2` (`1.26.4` target already reflected in custom Dockerfile and upstream requirements).
2. Re-run integration checks for `/yolo/detections`, `/yolo/debug_image`, and end-to-end camera-to-detection throughput.
3. Add/adjust health checks so container "Up" state correlates with node process health.
4. Once YOLO is stable, execute Phase 3+ validation (system stability, memory/CPU envelope, sustained detection rate).

## 6) Concise Status Statement

This is a **well-structured ROS 2 robotics perception workspace** with strong operational tooling and mostly working sensor infrastructure. The project is currently **blocked by a known and diagnosed YOLO container dependency incompatibility** (NumPy/cv_bridge ABI mismatch), with clear remediation paths already documented and partially prepared.
