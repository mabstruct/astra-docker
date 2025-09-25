# WebP Image Bridge - Sender Implementation Plan

## Objective
Implement WebP-based image transmission from Astra camera container to bypass NumPy API compatibility issues. Focus on sender-side implementation only.

## Architecture Overview

### Current (Broken) Flow:
```
Astra Container (NumPy 1.21.5) → sensor_msgs/Image → yolo_ros (NumPy 2.2.6) → CRASH
```

### New WebP Flow:
```
Astra Container → WebP Bridge Node → std_msgs/String (base64 WebP) → [Future: YOLO Consumer]
```

## Implementation Strategy

### Phase A: WebP Bridge Node Development
**Location**: Create as lightweight container or sidecar process
**Function**: Convert ROS Image messages to WebP-compressed strings

### Phase B: Container Integration  
**Deployment**: Add bridge to existing container stack
**Configuration**: Route camera topics through WebP bridge

### Phase C: Performance Optimization
**Compression**: Tune WebP quality vs size vs CPU usage
**Bandwidth**: Measure actual network traffic reduction

---

## Phase A: WebP Bridge Node Implementation

### A.1: Create WebP Bridge Node

#### File Structure:
```
/Users/mab/dev/ros_ws/src/webp_bridge/
├── package.xml
├── setup.py  
├── webp_bridge/
│   ├── __init__.py
│   └── webp_image_bridge.py
└── launch/
    └── webp_bridge.launch.py
```

#### A.1.1: Package Configuration
```bash
# Create package directory
mkdir -p /Users/mab/dev/ros_ws/src/webp_bridge/webp_bridge
mkdir -p /Users/mab/dev/ros_ws/src/webp_bridge/launch
```

#### A.1.2: Core Bridge Node Implementation
**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/webp_bridge/webp_image_bridge.py`

```python
#!/usr/bin/env python3
"""
WebP Image Bridge Node
Converts ROS Image messages to WebP-compressed strings for NumPy-agnostic transmission
"""

import rclpy
from rclpy.node import Node
from rclpy.qos import QoSProfile, QoSReliabilityPolicy, QoSHistoryPolicy
from sensor_msgs.msg import Image
from std_msgs.msg import String
import cv2
import numpy as np
import base64
from cv_bridge import CvBridge

class WebPImageBridge(Node):
    def __init__(self):
        super().__init__('webp_image_bridge')
        
        # Parameters for WebP compression
        self.declare_parameter('webp_quality', 90)      # 0-100, lossless=100
        self.declare_parameter('webp_lossless', True)   # True=lossless, False=lossy
        self.declare_parameter('input_topic', '/camera/color/image_raw')
        self.declare_parameter('output_topic', '/camera/webp_image')
        self.declare_parameter('publish_rate_limit', 10.0)  # Max Hz to limit CPU
        
        # Get parameters
        self.webp_quality = self.get_parameter('webp_quality').value
        self.webp_lossless = self.get_parameter('webp_lossless').value
        self.input_topic = self.get_parameter('input_topic').value
        self.output_topic = self.get_parameter('output_topic').value
        self.rate_limit = self.get_parameter('publish_rate_limit').value
        
        # cv_bridge for initial conversion (works in NumPy 1.x environment)
        self.bridge = CvBridge()
        
        # Rate limiting
        self.last_publish_time = self.get_clock().now()
        self.min_publish_interval = 1.0 / self.rate_limit
        
        # QoS profiles
        reliable_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.RELIABLE,
            history=QoSHistoryPolicy.KEEP_LAST,
            depth=1
        )
        
        best_effort_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.BEST_EFFORT,
            history=QoSHistoryPolicy.KEEP_LAST,
            depth=1
        )
        
        # Subscriber to camera images
        self.subscription = self.create_subscription(
            Image,
            self.input_topic,
            self.image_callback,
            reliable_qos
        )
        
        # Publisher for WebP strings
        self.publisher = self.create_publisher(
            String,
            self.output_topic,
            best_effort_qos
        )
        
        # Statistics tracking
        self.frames_received = 0
        self.frames_published = 0
        self.compression_ratios = []
        
        self.get_logger().info(f'WebP Bridge started: {self.input_topic} -> {self.output_topic}')
        self.get_logger().info(f'WebP settings: quality={self.webp_quality}, lossless={self.webp_lossless}')
        
        # Statistics timer
        self.stats_timer = self.create_timer(10.0, self.publish_stats)
    
    def image_callback(self, msg):
        """Convert ROS Image to WebP-encoded string"""
        try:
            self.frames_received += 1
            
            # Rate limiting
            current_time = self.get_clock().now()
            time_since_last = (current_time - self.last_publish_time).nanoseconds / 1e9
            if time_since_last < self.min_publish_interval:
                return
                
            # Convert ROS message to OpenCV image
            cv_image = self.bridge.imgmsg_to_cv2(msg, desired_encoding='bgr8')
            
            # WebP compression parameters
            if self.webp_lossless:
                encode_params = [cv2.IMWRITE_WEBP_QUALITY, 100]  # Lossless
            else:
                encode_params = [cv2.IMWRITE_WEBP_QUALITY, self.webp_quality]
                
            # Compress to WebP
            success, webp_buffer = cv2.imencode('.webp', cv_image, encode_params)
            
            if not success:
                self.get_logger().error('WebP encoding failed')
                return
            
            # Calculate compression stats
            original_size = len(msg.data)
            compressed_size = len(webp_buffer)
            compression_ratio = original_size / compressed_size
            self.compression_ratios.append(compression_ratio)
            
            # Create string message with metadata
            webp_msg = String()
            webp_data = {
                'timestamp': msg.header.stamp.sec + msg.header.stamp.nanosec / 1e9,
                'frame_id': msg.header.frame_id,
                'height': msg.height,
                'width': msg.width,
                'encoding': msg.encoding,
                'compressed_size': compressed_size,
                'original_size': original_size,
                'webp_data': base64.b64encode(webp_buffer).decode('utf-8')
            }
            
            # Serialize metadata + data as JSON string
            import json
            webp_msg.data = json.dumps(webp_data)
            
            # Publish
            self.publisher.publish(webp_msg)
            self.frames_published += 1
            self.last_publish_time = current_time
            
            # Log compression performance periodically
            if self.frames_published % 100 == 0:
                avg_ratio = sum(self.compression_ratios[-100:]) / min(100, len(self.compression_ratios))
                self.get_logger().info(f'Processed {self.frames_published} frames, avg compression: {avg_ratio:.1f}x')
                
        except Exception as e:
            self.get_logger().error(f'WebP bridge conversion failed: {e}')
    
    def publish_stats(self):
        """Publish performance statistics"""
        if self.compression_ratios:
            avg_ratio = sum(self.compression_ratios) / len(self.compression_ratios)
            self.get_logger().info(f'Stats: {self.frames_received} received, {self.frames_published} published, avg compression: {avg_ratio:.1f}x')

def main(args=None):
    rclpy.init(args=args)
    bridge = WebPImageBridge()
    
    try:
        rclpy.spin(bridge)
    except KeyboardInterrupt:
        pass
    finally:
        bridge.destroy_node()
        rclpy.shutdown()

if __name__ == '__main__':
    main()
```

#### A.1.3: Package Metadata Files

**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/package.xml`
```xml
<?xml version="1.0"?>
<?xml-model href="http://download.ros.org/schema/package_format3.xsd" schematypens="http://www.w3.org/2001/XMLSchema"?>
<package format="3">
  <name>webp_bridge</name>
  <version>1.0.0</version>
  <description>WebP image compression bridge for ROS</description>
  <maintainer email="dev@rosbot.local">ROSBot Dev</maintainer>
  <license>MIT</license>

  <depend>rclpy</depend>
  <depend>sensor_msgs</depend>
  <depend>std_msgs</depend>
  <depend>cv_bridge</depend>
  <depend>opencv-python</depend>

  <test_depend>ament_copyright</test_depend>
  <test_depend>ament_flake8</test_depend>
  <test_depend>ament_pep257</test_depend>
  <test_depend>python3-pytest</test_depend>

  <export>
    <build_type>ament_python</build_type>
  </export>
</package>
```

**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/setup.py`
```python
from setuptools import setup

package_name = 'webp_bridge'

setup(
    name=package_name,
    version='1.0.0',
    packages=[package_name],
    data_files=[
        ('share/ament_index/resource_index/packages',
            ['resource/' + package_name]),
        ('share/' + package_name, ['package.xml']),
        ('share/' + package_name + '/launch', ['launch/webp_bridge.launch.py']),
    ],
    install_requires=['setuptools'],
    zip_safe=True,
    maintainer='ROSBot Dev',
    maintainer_email='dev@rosbot.local',
    description='WebP image compression bridge for ROS',
    license='MIT',
    tests_require=['pytest'],
    entry_points={
        'console_scripts': [
            'webp_image_bridge = webp_bridge.webp_image_bridge:main',
        ],
    },
)
```

**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/resource/webp_bridge`
```
# Empty marker file for ament
```

#### A.1.4: Launch Configuration
**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/launch/webp_bridge.launch.py`

```python
from launch import LaunchDescription
from launch_ros.actions import Node
from launch.actions import DeclareLaunchArgument
from launch.substitutions import LaunchConfiguration

def generate_launch_description():
    
    # Launch arguments
    webp_quality_arg = DeclareLaunchArgument(
        'webp_quality',
        default_value='90',
        description='WebP quality (0-100, 100=lossless)'
    )
    
    webp_lossless_arg = DeclareLaunchArgument(
        'webp_lossless', 
        default_value='true',
        description='Use lossless WebP compression'
    )
    
    input_topic_arg = DeclareLaunchArgument(
        'input_topic',
        default_value='/camera/color/image_raw',
        description='Input image topic'
    )
    
    output_topic_arg = DeclareLaunchArgument(
        'output_topic',
        default_value='/camera/webp_image',
        description='Output WebP topic'
    )
    
    rate_limit_arg = DeclareLaunchArgument(
        'publish_rate_limit',
        default_value='10.0',
        description='Maximum publish rate (Hz)'
    )
    
    # WebP bridge node
    webp_bridge_node = Node(
        package='webp_bridge',
        executable='webp_image_bridge',
        name='webp_image_bridge',
        parameters=[{
            'webp_quality': LaunchConfiguration('webp_quality'),
            'webp_lossless': LaunchConfiguration('webp_lossless'),
            'input_topic': LaunchConfiguration('input_topic'),
            'output_topic': LaunchConfiguration('output_topic'),
            'publish_rate_limit': LaunchConfiguration('publish_rate_limit'),
        }],
        output='screen'
    )
    
    return LaunchDescription([
        webp_quality_arg,
        webp_lossless_arg,
        input_topic_arg, 
        output_topic_arg,
        rate_limit_arg,
        webp_bridge_node
    ])
```

---

## Phase B: Container Integration

### B.1: Standalone Bridge Container

#### B.1.1: WebP Bridge Dockerfile
**File**: `/Users/mab/dev/ros_ws/src/webp_bridge/Dockerfile.webp_bridge`

```dockerfile
ARG ROS_DISTRO=humble
FROM ros:${ROS_DISTRO}-ros-base

SHELL ["/bin/bash", "-c"]
WORKDIR /ws

# Install dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3-pip python3-opencv python3-cv-bridge \
      ros-${ROS_DISTRO}-sensor-msgs ros-${ROS_DISTRO}-std-msgs \
    && rm -rf /var/lib/apt/lists/*

# Copy webp_bridge package
COPY src/webp_bridge /ws/src/webp_bridge

# Build package
RUN source /opt/ros/${ROS_DISTRO}/setup.bash && \
    colcon build --packages-select webp_bridge

# Setup environment
RUN echo 'source /opt/ros/${ROS_DISTRO}/setup.bash' >> /root/.bashrc && \
    echo 'source /ws/install/setup.bash' >> /root/.bashrc

# Default command
CMD ["bash", "-c", "source /opt/ros/${ROS_DISTRO}/setup.bash && source /ws/install/setup.bash && ros2 launch webp_bridge webp_bridge.launch.py"]
```

### B.2: Update Container Orchestration

#### B.2.1: Enhanced compose.yaml
**Add WebP bridge service to existing compose.yaml:**

```yaml
  webp_bridge:
    image: webp_bridge:local
    container_name: webp_bridge
    restart: unless-stopped
    networks:
      - default
    depends_on:
      - astra
    environment:
      RMW_IMPLEMENTATION: rmw_fastrtps_cpp
      ROS_DOMAIN_ID: "0"
    command: >
      bash -c "source /opt/ros/humble/setup.bash &&
                source /ws/install/setup.bash &&
                ros2 launch webp_bridge webp_bridge.launch.py
                input_topic:=/camera/color/image_raw
                output_topic:=/camera/webp_image
                webp_quality:=90
                webp_lossless:=true
                publish_rate_limit:=10.0"
```

---

## Phase C: Performance Optimization

### C.1: WebP Compression Tuning

#### C.1.1: Quality vs Performance Matrix
```python
# Test different WebP settings for ROSBot ARM CPU:
test_configurations = [
    {'quality': 100, 'lossless': True,  'target': 'Maximum quality'},
    {'quality': 90,  'lossless': False, 'target': 'High quality, faster'},  
    {'quality': 80,  'lossless': False, 'target': 'Balanced'},
    {'quality': 70,  'lossless': False, 'target': 'Performance focused'},
]
```

#### C.1.2: Bandwidth Measurement
```bash
# Commands to measure actual network impact:
# Original ROS Image messages:
ros2 topic bw /camera/color/image_raw

# WebP compressed messages:  
ros2 topic bw /camera/webp_image

# Expected results:
# Original: ~30-50 MB/s (640x480x3x30fps = ~27MB/s raw)
# WebP:     ~3-8 MB/s  (5-10x compression typical)
```

### C.2: CPU Usage Optimization

#### C.2.1: Multi-threading WebP Encoding
```python
# Future enhancement: async WebP processing
import asyncio
import concurrent.futures

class AsyncWebPBridge:
    def __init__(self):
        self.executor = concurrent.futures.ThreadPoolExecutor(max_workers=2)
    
    async def encode_webp_async(self, cv_image):
        loop = asyncio.get_event_loop()
        return await loop.run_in_executor(
            self.executor, 
            self._encode_webp_sync, 
            cv_image
        )
```

---

## Implementation Timeline

### Phase A: Node Development (2-3 hours)
- [x] **A.1**: Create package structure and core node
- [ ] **A.2**: Build and test locally
- [ ] **A.3**: Validate WebP compression ratios

### Phase B: Container Integration (1-2 hours)  
- [ ] **B.1**: Build WebP bridge container
- [ ] **B.2**: Update compose.yaml configuration
- [ ] **B.3**: Deploy and test on ROSBot

### Phase C: Optimization (1-2 hours)
- [ ] **C.1**: Benchmark compression settings
- [ ] **C.2**: Measure bandwidth reduction  
- [ ] **C.3**: Optimize for ARM CPU constraints

## Success Criteria

### Functional Requirements ✅
- [ ] WebP bridge node successfully converts ROS Images to WebP strings
- [ ] Messages publish to `/camera/webp_image` topic
- [ ] No NumPy API dependencies in transmission path
- [ ] Lossless image quality preservation

### Performance Targets 📊
- [ ] Compression ratio: >4x size reduction
- [ ] Processing latency: <50ms per frame  
- [ ] CPU usage: <30% of one ARM core
- [ ] Publish rate: Sustained 5-10 Hz

### Integration Success 🎯
- [ ] Bridge container runs stably in compose stack
- [ ] Camera data flows through WebP pipeline
- [ ] Ready for future YOLO consumer implementation
- [ ] No impact on other ROSBot containers

---

**Status**: Ready for implementation
**Next Action**: Execute Phase A.1 - Create webp_bridge package structure
**Estimated Total Time**: 4-7 hours for complete sender-side implementation