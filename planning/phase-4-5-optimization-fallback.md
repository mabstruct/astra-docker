# Phase 4: Performance Optimization & Phase 5: Fallback Strategies

## Phase 4: Performance Optimization

### Objective
Optimize YOLO detection performance for ARM CPU constraints while maintaining acceptable accuracy and system stability.

## Phase 4 Execution

### 4.1: Model Optimization

#### Step 4.1.1: Model Size Reduction
```bash
# Test progression from larger to smaller models
models=("yolov8m.pt" "yolov8s.pt" "yolov8n.pt")

for model in "${models[@]}"; do
  echo "Testing model: $model"
  
  # Update compose configuration
  sed -i "s/model:=yolov8[nms]\.pt/model:=$model/g" compose.yaml
  
  # Restart yolo container
  docker compose restart yolo_ros
  
  # Wait for startup
  sleep 30
  
  # Measure performance
  echo "Performance test for $model:"
  timeout 60s docker exec yolo_ros bash -c "
    source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
    ros2 topic hz /yolo/detections --window 30
  " 2>/dev/null
  
  # Measure resource usage
  docker stats yolo_ros --no-stream
  
  echo "Press Enter to continue to next model..."
  read
done
```

#### Step 4.1.2: Resolution Optimization
```bash
# Test different input resolutions
resolutions=("640,480" "480,360" "320,240")

for res in "${resolutions[@]}"; do
  IFS=',' read -r width height <<< "$res"
  echo "Testing resolution: ${width}x${height}"
  
  # Update parameters
  docker compose down
  sed -i "s/imgsz_width:=[0-9]*/imgsz_width:=$width/g" compose.yaml
  sed -i "s/imgsz_height:=[0-9]*/imgsz_height:=$height/g" compose.yaml
  docker compose up -d yolo_ros
  
  sleep 30
  
  # Performance measurement
  timeout 60s docker exec yolo_ros bash -c "
    source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
    echo 'Detection rate:'
    ros2 topic hz /yolo/detections --window 20
  " 2>/dev/null
done
```

### 4.2: Processing Parameter Tuning

#### Step 4.2.1: Detection Threshold Optimization
```bash
# Test different confidence thresholds
thresholds=("0.3" "0.5" "0.7")

for threshold in "${thresholds[@]}"; do
  echo "Testing threshold: $threshold"
  
  # Update threshold
  docker compose down  
  sed -i "s/threshold:=[0-9.]*$/threshold:=$threshold/g" compose.yaml
  docker compose up -d yolo_ros
  
  sleep 20
  
  # Count detections with test object
  echo "Place test object in view and press Enter..."
  read
  
  docker exec yolo_ros bash -c "
    source /opt/ros/humble/setup.bash && source /ws/install/setup.bash
    echo 'Detection count with threshold $threshold:'
    timeout 10s ros2 topic echo /yolo/detections --field detections.size --once
  " 2>/dev/null
done
```

#### Step 4.2.2: Processing Optimization Flags
```bash
# Test performance-oriented parameters
cat > /tmp/optimize_params.sh << 'EOF'
#!/bin/bash
echo "Applying ARM CPU optimizations..."

# Update compose.yaml with optimized parameters
cat >> compose.yaml << 'PARAMS'
      half:=False         # FP16 may not help on ARM
      augment:=False      # Disable augmentation for speed
      agnostic_nms:=True  # Faster NMS
      max_det:=50         # Reduce max detections
      iou:=0.5           # Lower IoU for faster NMS
PARAMS

echo "Optimized parameters applied"
EOF

chmod +x /tmp/optimize_params.sh
/tmp/optimize_params.sh
```

### 4.3: System Resource Optimization

#### Step 4.3.1: Container Resource Limits
```bash
# Add resource limits to compose.yaml
cat > /tmp/add_limits.sh << 'EOF'
#!/bin/bash
echo "Adding container resource limits..."

# Backup original compose
cp compose.yaml compose.yaml.backup

# Add resource constraints to yolo_ros service
cat >> compose.yaml << 'LIMITS'
    deploy:
      resources:
        limits:
          cpus: '2.0'        # Limit to 2 CPU cores
          memory: 2G         # Limit memory usage
        reservations:
          cpus: '1.0'        # Reserve 1 core
          memory: 1G         # Reserve 1GB
LIMITS

echo "Resource limits added to yolo_ros service"
EOF

chmod +x /tmp/add_limits.sh
/tmp/add_limits.sh
```

#### Step 4.3.2: Docker Optimization
```bash
# Optimize Docker daemon for ARM performance
sudo tee /etc/docker/daemon.json << 'EOF'
{
  "storage-driver": "overlay2",
  "log-driver": "json-file",  
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "default-runtime": "runc",
  "experimental": false
}
EOF

sudo systemctl restart docker
```

---

## Phase 5: Fallback Strategies

### Objective  
Implement alternative architectures when local ARM processing cannot meet performance requirements.

## Phase 5 Implementation Options

### 5.1: Remote Processing Architecture

#### Step 5.1.1: Development Machine YOLO Server
```bash
# On development machine (powerful GPU/CPU)
cd /Users/mab/dev/ros_ws

# Configure for remote ROS communication
source rosmac_config/setup.sh  # Sets CycloneDDS + peer discovery

# Launch full-featured YOLO
ros2 launch yolo_bringup yolo.launch.py \
  model:=yolov8m.pt \
  device:=cuda:0 \
  input_image_topic:=/camera/color/image_raw \
  use_3d:=False \
  threshold:=0.5

# This will subscribe to camera topics from ROSBot over network
```

#### Step 5.1.2: ROSBot Minimal Configuration  
```bash
# On ROSBot - disable local yolo_ros, keep camera + hardware
ssh rosbot@<robot-ip>

# Create minimal compose configuration
cat > compose_minimal.yaml << 'EOF'
version: "3.8"

x-common-env: &ros_env
  RMW_IMPLEMENTATION: rmw_fastrtps_cpp
  ROS_DOMAIN_ID: "${ROS_DOMAIN_ID:-0}"

services:
  microros:
    image: husarion/micro-ros-agent:humble
    container_name: microros
    restart: unless-stopped
    environment: *ros_env
    devices:
      - "${SERIAL_PORT:?}:/dev/ttyS4"
    command: >
      ros2 run micro_ros_agent micro_ros_agent serial --dev /dev/ttyS4 -b 576000 -v6

  rosbot:
    image: husarion/rosbot:humble  
    container_name: rosbot
    restart: unless-stopped
    environment: *ros_env
    depends_on:
      - microros
    command: >
      ros2 launch rosbot_bringup bringup.launch.py

  astra:
    image: husarion/astra:humble
    container_name: astra
    privileged: true
    restart: unless-stopped
    environment: *ros_env
    devices:
      - "/dev/bus/usb:/dev/bus/usb"
    command: >
      ros2 launch astra_camera astra_mini.launch.py
      publish_point_cloud:=true depth_registration:=true

  rplidar:
    image: husarion/rplidar:humble
    container_name: rplidar
    restart: unless-stopped
    environment: *ros_env
    devices:
      - "/dev/ttyUSB0:/dev/ttyUSB0"
    command: >
      ros2 launch sllidar_ros2 sllidar_launch.py
      serial_baudrate:=256000
EOF

# Start minimal stack
docker compose -f compose_minimal.yaml up -d
```

#### Step 5.1.3: Network Validation
```bash
# Test cross-platform ROS communication
# On development machine:
ros2 topic list | grep camera
ros2 topic hz /camera/color/image_raw

# Should see camera topics from ROSBot over network
# On ROSBot:  
docker exec -it astra bash -c "
  source /opt/ros/humble/setup.bash
  ros2 topic list | grep yolo
"
# Should see YOLO topics from development machine
```

### 5.2: Translation Node Architecture

#### Step 5.2.1: Lightweight Image Bridge
```python
# Create bridge node to handle format/QoS translation
# File: /ws/src/image_bridge_node.py

import rclpy
from rclpy.node import Node
from rclpy.qos import QoSProfile, QoSReliabilityPolicy, QoSHistoryPolicy
from sensor_msgs.msg import Image
from cv_bridge import CvBridge
import cv2

class ImageBridgeNode(Node):
    def __init__(self):
        super().__init__('image_bridge_node')
        
        self.bridge = CvBridge()
        
        # Subscribe to Astra with reliable QoS
        reliable_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.RELIABLE,
            history=QoSHistoryPolicy.KEEP_LAST,
            depth=1
        )
        
        self.subscription = self.create_subscription(
            Image, 
            '/camera/color/image_raw',
            self.image_callback,
            reliable_qos
        )
        
        # Publish converted image with best effort QoS
        best_effort_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.BEST_EFFORT,
            history=QoSHistoryPolicy.KEEP_LAST, 
            depth=1
        )
        
        self.publisher = self.create_publisher(
            Image,
            '/camera/image_converted', 
            best_effort_qos
        )
        
    def image_callback(self, msg):
        try:
            # Convert to OpenCV format
            cv_image = self.bridge.imgmsg_to_cv2(msg, "bgr8")
            
            # Optional: Resize for performance
            height, width = cv_image.shape[:2]
            if width > 640:
                scale = 640.0 / width
                new_width = int(width * scale)
                new_height = int(height * scale)
                cv_image = cv2.resize(cv_image, (new_width, new_height))
            
            # Convert back to ROS message with fresh timestamp
            new_msg = self.bridge.cv2_to_imgmsg(cv_image, "bgr8")
            new_msg.header = msg.header
            new_msg.header.stamp = self.get_clock().now().to_msg()
            
            self.publisher.publish(new_msg)
            
        except Exception as e:
            self.get_logger().error(f'Bridge conversion failed: {e}')

def main():
    rclpy.init()
    node = ImageBridgeNode()
    
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.destroy_node()
        rclpy.shutdown()

if __name__ == '__main__':
    main()
```

#### Step 5.2.2: Bridge Container Deployment
```dockerfile
# Create lightweight bridge container
# File: Dockerfile.bridge

FROM ros:humble-ros-base

RUN apt-get update && apt-get install -y \
    python3-cv-bridge \
    python3-opencv \
    ros-humble-sensor-msgs \
    && rm -rf /var/lib/apt/lists/*

COPY image_bridge_node.py /ws/
WORKDIR /ws

CMD ["python3", "image_bridge_node.py"]
```

### 5.3: Hybrid Local/Remote Processing

#### Step 5.3.1: Edge Detection + Remote Classification
```bash
# ROSBot: Run lightweight edge detection
docker run --rm --network husarion_ws_default \
  -e RMW_IMPLEMENTATION=rmw_fastrtps_cpp \
  opencv_edge_detector \
  # Simple edge detection to identify regions of interest

# Development machine: Full YOLO on ROI regions only  
ros2 run yolo_ros roi_classifier \
  --input_topic /edge_regions \
  --model yolov8m.pt \
  --device cuda:0
```

---

## Decision Matrix for Phase 4/5

### Criteria for Phase 4 Success ✅
- Detection rate >1 Hz sustained
- Memory usage <80%  
- CPU usage <90% average
- Stable operation >2 hours
- Acceptable accuracy for use case

### Triggers for Phase 5 Fallback ❌
- Detection rate <0.5 Hz consistently
- Frequent OOM kills or container crashes  
- CPU usage >95% causing system instability
- Unacceptable detection accuracy/latency

### Phase 5 Option Selection

| Scenario | Recommended Fallback | Reasoning |
|----------|---------------------|-----------|
| Good network, powerful dev machine | **Remote Processing** (5.1) | Best performance, minimal robot changes |
| Poor network, container conflicts | **Translation Node** (5.2) | Local processing, compatibility bridge |
| Partial requirements met | **Hybrid Processing** (5.3) | Optimize for specific use case |
| Complete failure | **External YOLO Service** | Cloud/edge processing service |

---

**Phase 4/5 Status**: Execute after Phase 3 results analysis  
**Decision Point**: Performance metrics determine Phase 4 optimization vs Phase 5 fallback
**Success Metric**: Functional object detection meeting use case requirements