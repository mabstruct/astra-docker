# AI Coding Agent Instructions for yolo_ros

## Project Overview
This is a ROS 2 package that wraps Ultralytics YOLO models for object detection, tracking, instance segmentation, human pose estimation, and 3D detection. The project targets **ROSBot 2 PRO deployment** with severe resource constraints (32GB storage) requiring CPU-only inference and careful dependency management through containerized architecture.

## ROSBot Container Architecture

### Container Stack (compose.yaml)
```
husarion/rosbot:humble → microros → hardware control
husarion/astra:humble → /camera/color/image_raw → camera data
yolo_ros_cpu:local → /yolo/detections → object detection (CPU-only)
husarion/rplidar:humble → lidar data
husarion/micro-ros-agent:humble → hardware bridge
```

**Critical Constraint**: 32GB storage limit requires CPU-only YOLO with pinned dependencies.

### Core Components & Message Flow
```
Orbbec Astra camera → yolo_node (CPU) → [tracking_node] → debug_node
     ↓                        ↓              ↓              ↓
/camera/color/image_raw  /yolo/detections  /yolo/tracking  /yolo/debug_image
```

**ROSBot-specific routing**: `input_image_topic:=/camera/color/image_raw` (Astra camera), `device:=cpu`, `use_3d:=False`

### Key Message Types
- `yolo_msgs/Detection`: Single detection with bbox, class, score, optional mask/keypoints/3D data
- `yolo_msgs/DetectionArray`: Array of detections with header timestamp
- All nodes use message_filters for temporal synchronization of image+detection streams

## Development Patterns

### Lifecycle Node Pattern
All nodes inherit from `LifecycleNode` for predictable state management:
- **configure**: Load models, declare parameters, create publishers
- **activate**: Start subscribers and message synchronizers  
- **deactivate**: Stop processing, maintain model in memory
- **cleanup**: Release resources

Resource optimization: Models stay loaded during inactive state, only subscribers are deactivated.

### Launch File Convention
- `yolo.launch.py`: Main launch file with conditional node loading via `OpaqueFunction`
- Model-specific launchers (`yolov8.launch.py`, etc.) set default model parameters
- All parameters have detailed descriptions and validation choices
- Use `PythonExpression` for conditional node launching

### Code Style & Standards
- Black formatter enforced (90 character line limit) via GitHub Actions
- GPL-3.0 license headers required on all Python files
- Type hints required: `from typing import List, Dict`
- Clear separation between inference params and ROS params in node declarations

## ROSBot Deployment Workflows

### Robot-Local yolo_cpu Container
**Critical**: This project uses a custom `yolo_cpu` implementation (`src/yolo_cpu/Dockerfile.yolo_cpu`) specifically optimized for ROSBot constraints, NOT the original GPU-enabled yolo_ros.

```bash
# Build robot-specific CPU container (from development workspace)
docker build -f src/yolo_cpu/Dockerfile.yolo_cpu -t yolo_ros_cpu:local .

# Deploy to ROSBot via compose (references yolo_ros_cpu:local image)
cd rosbot_config  
export SERIAL_PORT=/dev/ttyUSB0 LIDAR_SERIAL=/dev/ttyUSB1 ROS_DOMAIN_ID=0
docker compose up

# Robot access for debugging
ssh rosbot@<robot-ip>  # ROSBot credentials required for AI agent access
```

### yolo_cpu Version Resolution Strategy
**Root Issue**: Husarion containers (astra, rosbot) built with NumPy 1.x, but standard yolo_ros pulls NumPy 2.x causing cv_bridge incompatibility.

**yolo_cpu Solution**:
- Pins `numpy==1.26.4` to match Husarion container expectations
- Uses `opencv-python-headless<4.11` (no GUI dependencies for headless robot)  
- Installs PyTorch CPU-only from `https://download.pytorch.org/whl/cpu` (smaller footprint)
- Sets `ULTRALYTICS_IGNORE_REQUIREMENTS=1` to prevent runtime dependency conflicts
- Clones upstream yolo_ros but builds with controlled dependencies

### Cross-Platform Development  
```bash
# macOS development environment
source rosmac_config/setup.sh  # Sets CycloneDDS + peer discovery
mamba activate ros2mac

# ROSBot runtime environment  
export RMW_IMPLEMENTATION=rmw_fastrtps_cpp  # FastRTPS for container compatibility
```

## ROSBot Integration Specifics

### Orbbec Astra Camera Integration
- **Topic**: `/camera/color/image_raw` (not `/camera/rgb/image_raw`)
- **Container**: `husarion/astra:humble` with `publish_point_cloud:=true depth_registration:=true`
- **Dependency chain**: astra container must start before yolo_ros container

### CPU-Only Model Constraints  
- **Required**: `device:=cpu`, `model:=yolov8n.pt` (smallest model), `use_3d:=False`
- **Performance**: ~2-5 FPS on ROSBot 2 PRO ARM processor vs ~30 FPS GPU
- **Memory**: Models stay loaded during lifecycle inactive state for faster activation

### Alternative Architecture Strategies
1. **Current Approach**: Custom `yolo_cpu` container with dependency pinning (implemented)
2. **ROS Translation Layer**: Create lightweight bridge node for format/QoS conversion between containers
3. **Remote Processing**: Run yolo_ros on development machine, use ROS network for robot communication  
4. **Container Synchronization**: Update all Husarion containers to compatible numpy/OpenCV versions
5. **Hybrid Local/Remote**: Translation node on robot bridges to remote YOLO processing node

### Network Architecture Options
- **Local**: All containers on ROSBot (current setup, resource-constrained)
- **Distributed**: yolo_ros on laptop/desktop, camera/robot containers on ROSBot
- **Hybrid**: Translation node on ROSBot bridges to remote YOLO processing

### SSH Robot Access Pattern
```bash
# AI agent remote access workflow for ROSBot debugging
ssh user@<robot-ip>  # Store credentials securely
docker exec -it yolo_ros bash  # Access running container
ros2 topic echo /yolo/detections  # Validate detection output
```

## Troubleshooting Common ROSBot Issues

### yolo_cpu Container Debugging
- **Build failures**: Ensure `src/yolo_cpu/Dockerfile.yolo_cpu` exists and builds with pinned dependencies
- **Runtime numpy conflicts**: `docker exec -it yolo_ros python3 -c "import numpy; print(numpy.__version__)"` should show 1.26.4
- **Topic mismatch**: Verify Astra publishes to `/camera/color/image_raw`, yolo_cpu subscribes correctly
- **Image incompatibility**: Check if cv_bridge can convert between Astra output and YOLO input formats

### Performance Optimization
- **Model selection**: yolov8n.pt < yolov8s.pt < yolov8m.pt (size vs accuracy tradeoff)
- **Resource monitoring**: `docker stats` to track container memory/CPU usage
- **Inference tuning**: Lower `imgsz_width/height`, increase `threshold` to reduce computations

### Network Debugging
```bash
# Cross-platform ROS communication test
ros2 topic list  # Should see topics from all containers
ros2 topic hz /camera/color/image_raw  # Camera frame rate
ros2 run rqt_graph rqt_graph  # Visualize node connections
```

### yolo_cpu Development Workflow
```bash
# Local development cycle
cd /Users/mab/dev/ros_ws
docker build -f src/yolo_cpu/Dockerfile.yolo_cpu -t yolo_ros_cpu:local .
# Test locally first, then deploy to robot

# Robot deployment 
scp rosbot_config/compose.yaml rosbot@<robot-ip>:~/
ssh rosbot@<robot-ip>
docker compose up yolo_ros  # Start only yolo_cpu container for testing
```

**Key Difference**: Always work with `yolo_cpu` variant, not upstream yolo_ros, when targeting ROSBot deployment.