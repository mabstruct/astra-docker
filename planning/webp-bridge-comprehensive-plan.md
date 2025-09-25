# WebP Image Bridge - Comprehensive Implementation Plan

**Date**: September 25, 2025  
**Objective**: Implement WebP-based image compression bridge to resolve NumPy API compatibility issues between Astra (NumPy 1.21.5) and YOLO (NumPy 2.2.6) containers on ROSBot 2 PRO.

## 🎯 Executive Summary

### Problem Statement
ROSBot object detection system fails due to NumPy API incompatibility:
- **Astra Container**: NumPy 1.21.5 (legacy `_ARRAY_API`)
- **YOLO Container**: NumPy 2.2.6 (modern API structure)  
- **Failure Point**: `cv_bridge` expects NumPy 1.x API structure but receives NumPy 2.x arrays
- **Error**: `AttributeError: module 'numpy' has no attribute '_ARRAY_API'`

### Solution Architecture
Replace direct ROS Image message transfer with WebP-compressed `sensor_msgs/CompressedImage`:

```
Current (Broken):
Astra Container → sensor_msgs/Image (NumPy 1.x) → cv_bridge → YOLO (NumPy 2.x) → CRASH

New (NumPy-Agnostic):
Astra Container → WebP Bridge → sensor_msgs/CompressedImage → YOLO Consumer → SUCCESS
```

### Key Benefits
- ✅ **NumPy Independence**: Binary WebP data bypasses NumPy API entirely
- ✅ **Bandwidth Reduction**: 4-10x compression (50MB/s → 5-10MB/s)
- ✅ **Standard ROS Messages**: Uses `sensor_msgs/CompressedImage` (no custom types)
- ✅ **Container Isolation**: Bridge runs independently, no version conflicts
- ✅ **ARM Optimized**: CPU usage tuned for ROSBot hardware constraints

---

## 🏗️ Technical Architecture

### Message Flow Design

#### Current Problematic Flow:
```mermaid
graph LR
    A[Astra Camera] --> B[sensor_msgs/Image]
    B --> C[cv_bridge NumPy 1.x]
    C --> D[YOLO NumPy 2.x]
    D --> E[CRASH: _ARRAY_API]
```

#### New WebP Bridge Flow:
```mermaid
graph LR
    A[Astra Camera] --> B[sensor_msgs/Image]
    B --> C[WebP Bridge]
    C --> D[sensor_msgs/CompressedImage]
    D --> E[WebP Consumer]
    E --> F[YOLO Processing]
```

### Container Architecture
```yaml
# Updated ROSBot Container Stack
services:
  astra:          # Existing - NumPy 1.21.5
    # Publishes: /camera/color/image_raw (sensor_msgs/Image)
    
  webp_bridge:    # NEW - NumPy agnostic
    # Subscribes: /camera/color/image_raw
    # Publishes: /camera/webp_compressed (sensor_msgs/CompressedImage)
    
  yolo_ros:       # Updated - NumPy 2.2.6  
    # Subscribes: /camera/webp_compressed
    # No cv_bridge dependency for image input
```

### Data Format Specification

#### Input: `sensor_msgs/Image`
```python
# Standard ROS camera message from Astra
std_msgs/Header header
uint32 height          # 480
uint32 width           # 640  
string encoding        # "bgr8"
uint8 is_bigendian     # 0
uint32 step            # 1920 (width * channels)
uint8[] data           # Raw pixel data (NumPy dependent)
```

#### Output: `sensor_msgs/CompressedImage`
```python
# WebP compressed message (NumPy independent)
std_msgs/Header header    # Preserved from input
string format            # "webp"
uint8[] data             # Raw WebP bytes (NO Base64!)
```

#### Compression Metadata (Optional Custom Topic)
```python
# Additional performance monitoring
std_msgs/Header header
float32 compression_ratio    # Original size / compressed size
float32 compression_time_ms  # Processing latency
uint32 original_size        # Bytes before compression  
uint32 compressed_size      # Bytes after compression
string webp_settings        # Quality/lossless parameters
```

---

## 🛠️ Implementation Details

### Phase 1: WebP Bridge Node Development

#### 1.1 Package Structure
```bash
/Users/mab/dev/ros_ws/src/webp_bridge/
├── package.xml                    # ROS 2 package metadata
├── setup.py                       # Python package configuration  
├── setup.cfg                      # Build configuration
├── resource/webp_bridge           # Ament marker file
├── webp_bridge/
│   ├── __init__.py
│   └── webp_image_bridge.py       # Core bridge node
├── launch/
│   ├── webp_bridge.launch.py      # Standard launch
│   └── webp_bridge_tuned.launch.py # ARM-optimized settings
├── config/
│   ├── webp_default.yaml          # Default parameters
│   └── webp_rosbot.yaml           # ROSBot-specific tuning
└── test/
    ├── test_webp_bridge.py         # Unit tests
    └── test_compression_ratios.py  # Performance benchmarks
```

#### 1.2 Core Bridge Node Implementation

**File**: `webp_bridge/webp_image_bridge.py`

```python
#!/usr/bin/env python3
"""
WebP Image Bridge Node - ROSBot Optimized
Converts sensor_msgs/Image to sensor_msgs/CompressedImage using WebP compression
Bypasses NumPy API compatibility issues between containers
"""

import rclpy
from rclpy.node import Node
from rclpy.qos import QoSProfile, QoSReliabilityPolicy, QoSHistoryPolicy, QoSDurabilityPolicy
from sensor_msgs.msg import Image, CompressedImage
from std_msgs.msg import Header
import cv2
import numpy as np
from cv_bridge import CvBridge
import time
import threading
from collections import deque

class WebPImageBridge(Node):
    def __init__(self):
        super().__init__('webp_image_bridge')
        
        # Declare parameters with ROSBot-optimized defaults
        self.declare_parameter('webp_quality', 85)           # Balanced quality/performance
        self.declare_parameter('webp_lossless', False)       # Lossy for better compression  
        self.declare_parameter('webp_method', 4)             # Compression method (0-6, 4=balanced)
        self.declare_parameter('input_topic', '/camera/color/image_raw')
        self.declare_parameter('output_topic', '/camera/webp_compressed')
        self.declare_parameter('stats_topic', '/webp_bridge/stats')
        self.declare_parameter('publish_rate_limit', 8.0)    # Max Hz (ROSBot CPU limit)
        self.declare_parameter('enable_stats', True)         # Performance monitoring
        self.declare_parameter('stats_window_size', 50)      # Rolling average window
        
        # Get parameters
        self.webp_quality = self.get_parameter('webp_quality').value
        self.webp_lossless = self.get_parameter('webp_lossless').value  
        self.webp_method = self.get_parameter('webp_method').value
        self.input_topic = self.get_parameter('input_topic').value
        self.output_topic = self.get_parameter('output_topic').value
        self.stats_topic = self.get_parameter('stats_topic').value
        self.rate_limit = self.get_parameter('publish_rate_limit').value
        self.enable_stats = self.get_parameter('enable_stats').value
        self.stats_window = self.get_parameter('stats_window_size').value
        
        # Validate parameters
        self.webp_quality = max(0, min(100, self.webp_quality))
        self.webp_method = max(0, min(6, self.webp_method))
        
        # Initialize cv_bridge (works in NumPy 1.x Astra environment)
        self.bridge = CvBridge()
        
        # Rate limiting
        self.last_publish_time = time.time()
        self.min_publish_interval = 1.0 / self.rate_limit if self.rate_limit > 0 else 0
        
        # Statistics tracking
        self.stats_lock = threading.Lock()
        self.compression_ratios = deque(maxlen=self.stats_window)
        self.compression_times = deque(maxlen=self.stats_window)
        self.frames_received = 0
        self.frames_published = 0
        self.frames_dropped = 0
        
        # QoS Profiles optimized for ROSBot network
        camera_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.BEST_EFFORT,  # Camera can drop frames
            history=QoSHistoryPolicy.KEEP_LAST,
            depth=1,  # Only latest image matters
            durability=QoSDurabilityPolicy.VOLATILE
        )
        
        compressed_qos = QoSProfile(
            reliability=QoSReliabilityPolicy.RELIABLE,     # Ensure compressed delivery
            history=QoSHistoryPolicy.KEEP_LAST, 
            depth=2,  # Small buffer for processing
            durability=QoSDurabilityPolicy.VOLATILE
        )
        
        # Subscriber to camera images  
        self.subscription = self.create_subscription(
            Image,
            self.input_topic,
            self.image_callback,
            camera_qos
        )
        
        # Publisher for WebP compressed images
        self.publisher = self.create_publisher(
            CompressedImage,
            self.output_topic, 
            compressed_qos
        )
        
        # Optional statistics publisher
        if self.enable_stats:
            from webp_bridge_msgs.msg import CompressionStats  # Custom message
            self.stats_publisher = self.create_publisher(
                CompressionStats,
                self.stats_topic,
                QoSProfile(depth=10)
            )
            # Statistics timer
            self.stats_timer = self.create_timer(5.0, self.publish_statistics)
        
        # WebP encoding parameters (optimized for ARM CPU)
        if self.webp_lossless:
            self.encode_params = [
                cv2.IMWRITE_WEBP_QUALITY, 100,  # Lossless mode
                cv2.IMWRITE_WEBP_METHOD, min(self.webp_method, 2)  # Faster method for lossless
            ]
        else:
            self.encode_params = [
                cv2.IMWRITE_WEBP_QUALITY, self.webp_quality,
                cv2.IMWRITE_WEBP_METHOD, self.webp_method
            ]
        
        self.get_logger().info(f'WebP Bridge initialized:')
        self.get_logger().info(f'  Input:  {self.input_topic}')
        self.get_logger().info(f'  Output: {self.output_topic}')
        self.get_logger().info(f'  WebP:   quality={self.webp_quality}, lossless={self.webp_lossless}, method={self.webp_method}')
        self.get_logger().info(f'  Rate:   max {self.rate_limit} Hz')
        
    def image_callback(self, msg: Image):
        """Convert ROS Image to WebP CompressedImage - NumPy API Independent"""
        start_time = time.time()
        
        with self.stats_lock:
            self.frames_received += 1
        
        try:
            # Rate limiting check
            current_time = time.time()
            if self.min_publish_interval > 0:
                time_since_last = current_time - self.last_publish_time
                if time_since_last < self.min_publish_interval:
                    with self.stats_lock:
                        self.frames_dropped += 1
                    return
            
            # Convert ROS Image to OpenCV format
            # This uses cv_bridge in the NumPy 1.x environment (Astra container)
            try:
                cv_image = self.bridge.imgmsg_to_cv2(msg, desired_encoding='bgr8')
            except Exception as bridge_error:
                self.get_logger().error(f'cv_bridge conversion failed: {bridge_error}')
                return
                
            # WebP compression - produces raw bytes (NumPy independent)
            success, webp_buffer = cv2.imencode('.webp', cv_image, self.encode_params)
            
            if not success:
                self.get_logger().error('WebP encoding failed')
                return
            
            # Create sensor_msgs/CompressedImage (NO Base64 encoding!)
            compressed_msg = CompressedImage()
            compressed_msg.header = msg.header        # Preserve timestamp and frame_id
            compressed_msg.format = "webp"            # Standard format identifier
            compressed_msg.data = webp_buffer.tobytes()  # Raw WebP bytes
            
            # Publish compressed message
            self.publisher.publish(compressed_msg)
            
            # Update statistics
            with self.stats_lock:
                self.frames_published += 1
                self.last_publish_time = current_time
                
                # Performance metrics
                original_size = len(msg.data)
                compressed_size = len(webp_buffer)
                compression_ratio = original_size / compressed_size if compressed_size > 0 else 0
                compression_time = (time.time() - start_time) * 1000  # ms
                
                self.compression_ratios.append(compression_ratio)
                self.compression_times.append(compression_time)
                
                # Periodic logging
                if self.frames_published % 100 == 0:
                    avg_ratio = sum(self.compression_ratios) / len(self.compression_ratios)
                    avg_time = sum(self.compression_times) / len(self.compression_times)
                    self.get_logger().info(
                        f'Processed {self.frames_published} frames: '
                        f'avg compression {avg_ratio:.1f}x, '
                        f'avg time {avg_time:.1f}ms'
                    )
                    
        except Exception as e:
            self.get_logger().error(f'WebP bridge processing failed: {e}')
    
    def publish_statistics(self):
        """Publish compression performance statistics"""
        if not self.enable_stats or len(self.compression_ratios) == 0:
            return
            
        with self.stats_lock:
            # Calculate statistics
            avg_compression_ratio = sum(self.compression_ratios) / len(self.compression_ratios)
            avg_compression_time = sum(self.compression_times) / len(self.compression_times)
            
            # Create statistics message
            from webp_bridge_msgs.msg import CompressionStats
            stats_msg = CompressionStats()
            stats_msg.header = Header()
            stats_msg.header.stamp = self.get_clock().now().to_msg()
            stats_msg.header.frame_id = "webp_bridge"
            
            stats_msg.frames_received = self.frames_received
            stats_msg.frames_published = self.frames_published
            stats_msg.frames_dropped = self.frames_dropped
            stats_msg.avg_compression_ratio = avg_compression_ratio
            stats_msg.avg_compression_time_ms = avg_compression_time
            stats_msg.webp_quality = float(self.webp_quality)
            stats_msg.webp_lossless = self.webp_lossless
            
            self.stats_publisher.publish(stats_msg)
    
    def destroy_node(self):
        """Cleanup on shutdown"""
        if self.enable_stats and len(self.compression_ratios) > 0:
            with self.stats_lock:
                final_ratio = sum(self.compression_ratios) / len(self.compression_ratios)
                final_time = sum(self.compression_times) / len(self.compression_times)
                
            self.get_logger().info(f'WebP Bridge shutdown statistics:')
            self.get_logger().info(f'  Frames: {self.frames_received} received, {self.frames_published} published, {self.frames_dropped} dropped')
            self.get_logger().info(f'  Performance: {final_ratio:.1f}x compression, {final_time:.1f}ms avg processing')
            
        super().destroy_node()

def main(args=None):
    rclpy.init(args=args)
    
    try:
        bridge = WebPImageBridge()
        rclpy.spin(bridge)
    except KeyboardInterrupt:
        pass
    finally:
        if 'bridge' in locals():
            bridge.destroy_node()
        rclpy.shutdown()

if __name__ == '__main__':
    main()
```

#### 1.3 Package Configuration Files

**File**: `package.xml`
```xml
<?xml version="1.0"?>
<?xml-model href="http://download.ros.org/schema/package_format3.xsd" schematypens="http://www.w3.org/2001/XMLSchema"?>
<package format="3">
  <name>webp_bridge</name>
  <version>1.0.0</version>
  <description>WebP image compression bridge for NumPy-agnostic ROS image transmission</description>
  
  <maintainer email="dev@rosbot.local">ROSBot Dev Team</maintainer>
  <license>MIT</license>
  
  <author>AI Assistant</author>
  
  <buildtool_depend>ament_cmake_python</buildtool_depend>
  
  <!-- Core ROS dependencies -->
  <depend>rclpy</depend>
  <depend>sensor_msgs</depend>
  <depend>std_msgs</depend>
  
  <!-- Image processing -->
  <depend>cv_bridge</depend>
  <depend>opencv-python</depend>
  
  <!-- Optional custom message -->
  <depend>webp_bridge_msgs</depend>
  
  <!-- Testing -->
  <test_depend>ament_copyright</test_depend>
  <test_depend>ament_flake8</test_depend>
  <test_depend>ament_pep257</test_depend>
  <test_depend>python3-pytest</test_depend>
  
  <export>
    <build_type>ament_python</build_type>
  </export>
</package>
```

**File**: `setup.py`
```python
from setuptools import setup, find_packages
import os
from glob import glob

package_name = 'webp_bridge'

setup(
    name=package_name,
    version='1.0.0',
    packages=find_packages(exclude=['test']),
    data_files=[
        ('share/ament_index/resource_index/packages',
            ['resource/' + package_name]),
        ('share/' + package_name, ['package.xml']),
        ('share/' + package_name + '/launch', glob('launch/*.launch.py')),
        ('share/' + package_name + '/config', glob('config/*.yaml')),
    ],
    install_requires=[
        'setuptools',
        'opencv-python>=4.5.0',
        'numpy>=1.19.0',  # Flexible NumPy version support
    ],
    zip_safe=True,
    maintainer='ROSBot Dev Team',
    maintainer_email='dev@rosbot.local', 
    description='WebP image compression bridge for NumPy-agnostic ROS image transmission',
    license='MIT',
    tests_require=['pytest'],
    entry_points={
        'console_scripts': [
            'webp_image_bridge = webp_bridge.webp_image_bridge:main',
        ],
    },
)
```

#### 1.4 Launch Files

**File**: `launch/webp_bridge.launch.py`
```python
from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument, LogInfo
from launch.substitutions import LaunchConfiguration, TextSubstitution
from launch_ros.actions import Node
from launch.conditions import IfCondition

def generate_launch_description():
    
    # Launch arguments with ROSBot-optimized defaults
    webp_quality_arg = DeclareLaunchArgument(
        'webp_quality',
        default_value='85',
        description='WebP quality (0-100): 85=balanced for ROSBot ARM CPU'
    )
    
    webp_lossless_arg = DeclareLaunchArgument(
        'webp_lossless',
        default_value='false', 
        description='Use lossless WebP compression (higher CPU usage)'
    )
    
    webp_method_arg = DeclareLaunchArgument(
        'webp_method',
        default_value='4',
        description='WebP compression method (0-6): 4=balanced speed/compression'
    )
    
    input_topic_arg = DeclareLaunchArgument(
        'input_topic',
        default_value='/camera/color/image_raw',
        description='Input image topic from Astra camera'
    )
    
    output_topic_arg = DeclareLaunchArgument(
        'output_topic', 
        default_value='/camera/webp_compressed',
        description='Output compressed image topic'
    )
    
    rate_limit_arg = DeclareLaunchArgument(
        'publish_rate_limit',
        default_value='8.0',
        description='Maximum publish rate (Hz) - ROSBot CPU constraint'
    )
    
    enable_stats_arg = DeclareLaunchArgument(
        'enable_stats',
        default_value='true',
        description='Enable compression statistics publishing'
    )
    
    namespace_arg = DeclareLaunchArgument(
        'namespace',
        default_value='',
        description='Node namespace'
    )
    
    # WebP bridge node
    webp_bridge_node = Node(
        package='webp_bridge',
        executable='webp_image_bridge',
        name='webp_image_bridge',
        namespace=LaunchConfiguration('namespace'),
        parameters=[{
            'webp_quality': LaunchConfiguration('webp_quality'),
            'webp_lossless': LaunchConfiguration('webp_lossless'),
            'webp_method': LaunchConfiguration('webp_method'), 
            'input_topic': LaunchConfiguration('input_topic'),
            'output_topic': LaunchConfiguration('output_topic'),
            'publish_rate_limit': LaunchConfiguration('publish_rate_limit'),
            'enable_stats': LaunchConfiguration('enable_stats'),
        }],
        output='screen',
        emulate_tty=True,
        ros_arguments=['--log-level', 'info']
    )
    
    # Startup message
    startup_log = LogInfo(
        msg=TextSubstitution(text=[
            'Starting WebP Bridge: ',
            LaunchConfiguration('input_topic'),
            ' -> ',  
            LaunchConfiguration('output_topic'),
            ' (quality=', LaunchConfiguration('webp_quality'), ')'
        ])
    )
    
    return LaunchDescription([
        startup_log,
        webp_quality_arg,
        webp_lossless_arg,
        webp_method_arg,
        input_topic_arg,
        output_topic_arg, 
        rate_limit_arg,
        enable_stats_arg,
        namespace_arg,
        webp_bridge_node
    ])
```

**File**: `config/webp_rosbot.yaml`
```yaml
# ROSBot-optimized WebP bridge configuration
# Tuned for ARM CPU constraints and network efficiency

webp_image_bridge:
  ros__parameters:
    # Compression settings (balanced for ROSBot performance)
    webp_quality: 80                    # Slightly lower for ARM CPU
    webp_lossless: false                # Lossy compression for speed
    webp_method: 3                      # Faster compression method
    
    # Topic configuration
    input_topic: "/camera/color/image_raw"
    output_topic: "/camera/webp_compressed" 
    stats_topic: "/webp_bridge/stats"
    
    # Performance tuning
    publish_rate_limit: 6.0             # Conservative rate for ARM CPU
    enable_stats: true
    stats_window_size: 30               # Smaller window for memory
    
    # QoS settings are handled in code for optimal ROSBot networking
```

---

### Phase 2: Container Integration

#### 2.1 WebP Bridge Dockerfile

**File**: `Dockerfile.webp_bridge`
```dockerfile
# WebP Bridge Container - ROSBot ARM64 Optimized
ARG ROS_DISTRO=humble
FROM ros:${ROS_DISTRO}-ros-base

SHELL ["/bin/bash", "-c"]
WORKDIR /ws

# Install dependencies optimized for ARM64
RUN apt-get update && apt-get install -y --no-install-recommends \
      # Core Python packages
      python3-pip python3-dev \
      # OpenCV and image processing 
      python3-opencv libopencv-dev \
      # ROS image handling
      ros-${ROS_DISTRO}-cv-bridge \
      ros-${ROS_DISTRO}-sensor-msgs \
      ros-${ROS_DISTRO}-std-msgs \
      # WebP support
      libwebp-dev libwebp6 \
      # Build tools
      build-essential cmake \
      # Cleanup
    && rm -rf /var/lib/apt/lists/* \
    && apt-get clean

# Install Python packages with ARM64 optimizations
RUN pip3 install --no-cache-dir \
      numpy>=1.19.0,<2.0.0 \
      opencv-python>=4.5.0 \
      Pillow

# Copy webp_bridge package
COPY src/webp_bridge /ws/src/webp_bridge

# Build ROS 2 package  
RUN source /opt/ros/${ROS_DISTRO}/setup.bash && \
    cd /ws && \
    colcon build \
      --packages-select webp_bridge \
      --cmake-args -DCMAKE_BUILD_TYPE=Release \
      --parallel-workers 2  # Limit for ARM CPU

# Setup environment
RUN echo 'source /opt/ros/${ROS_DISTRO}/setup.bash' >> /root/.bashrc && \
    echo 'source /ws/install/setup.bash' >> /root/.bashrc

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
  CMD ros2 node list | grep -q webp_image_bridge || exit 1

# Default startup
COPY scripts/webp_bridge_entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
ENTRYPOINT ["/entrypoint.sh"]

CMD ["ros2", "launch", "webp_bridge", "webp_bridge.launch.py"]
```

**File**: `scripts/webp_bridge_entrypoint.sh`
```bash
#!/bin/bash
# WebP Bridge Container Entrypoint

set -e

# Source ROS environment
source /opt/ros/${ROS_DISTRO}/setup.bash
source /ws/install/setup.bash

# Wait for Astra camera to be available
echo "Waiting for camera topics..."
timeout 60s bash -c 'until ros2 topic list | grep -q "/camera/color/image_raw"; do sleep 1; done' || {
    echo "ERROR: Camera topics not available after 60s timeout"
    exit 1
}

echo "Camera detected, starting WebP bridge..."

# Execute the command
exec "$@"
```

#### 2.2 Updated Docker Compose Configuration

**File**: `compose.yaml` (additions/modifications)
```yaml
services:
  # Existing services remain unchanged
  astra:
    # ... existing configuration
    # Publishes: /camera/color/image_raw (sensor_msgs/Image)
  
  # NEW: WebP compression bridge
  webp_bridge:
    build:
      context: .
      dockerfile: Dockerfile.webp_bridge
    image: webp_bridge:rosbot
    container_name: webp_bridge
    restart: unless-stopped
    depends_on:
      - astra
    networks:
      - default
    environment:
      RMW_IMPLEMENTATION: rmw_fastrtps_cpp
      ROS_DOMAIN_ID: "0"
      ROS_LOG_LEVEL: "INFO"
    volumes:
      - ./config/webp_rosbot.yaml:/ws/config/webp_bridge.yaml:ro
    command: >
      bash -c "source /opt/ros/humble/setup.bash &&
                source /ws/install/setup.bash &&
                ros2 launch webp_bridge webp_bridge.launch.py
                  --ros-args --params-file /ws/config/webp_bridge.yaml"
    healthcheck:
      test: ["CMD", "ros2", "topic", "list", "|", "grep", "/camera/webp_compressed"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 15s
  
  # MODIFIED: YOLO container to consume WebP  
  yolo_ros:
    # ... existing build configuration
    depends_on:
      - webp_bridge  # Changed from 'astra' to 'webp_bridge'
    environment:
      # ... existing environment
      WEBP_INPUT_TOPIC: "/camera/webp_compressed"  # New environment variable
    # ... rest of existing configuration
```

---

### Phase 3: YOLO Consumer Updates (Future Implementation)

#### 3.1 WebP Decompression Node

**Overview**: Update YOLO container to consume `sensor_msgs/CompressedImage` instead of `sensor_msgs/Image`

```python
# In yolo_ros container (NumPy 2.x environment)
def webp_callback(self, compressed_msg: CompressedImage):
    """Decompress WebP back to OpenCV format - NumPy 2.x compatible"""
    try:
        # Decode WebP bytes directly (no cv_bridge needed!)
        webp_bytes = np.frombuffer(compressed_msg.data, dtype=np.uint8) 
        cv_image = cv2.imdecode(webp_bytes, cv2.IMREAD_COLOR)
        
        if cv_image is None:
            self.get_logger().error('WebP decompression failed')
            return
            
        # Process with YOLO (NumPy 2.x environment) 
        detections = self.yolo_model(cv_image)
        
        # Continue with existing YOLO processing...
        
    except Exception as e:
        self.get_logger().error(f'WebP consumer error: {e}')
```

**Key Benefits of This Approach**:
- ✅ No `cv_bridge` needed for decompression  
- ✅ NumPy 2.x compatible throughout
- ✅ Direct OpenCV WebP decode → YOLO processing
- ✅ Preserves all metadata from original Image message

---

## 📊 Performance Analysis

### Expected Performance Improvements

#### Network Bandwidth Reduction
```bash
# Before (sensor_msgs/Image):
# 640x480x3 BGR @ 30fps = ~27.6 MB/s raw data 
# With ROS message overhead: ~30-35 MB/s

# After (sensor_msgs/CompressedImage WebP):  
# WebP compression ratio: 4-8x typical for camera images
# Compressed bandwidth: 4-8 MB/s (85% reduction)
```

#### CPU Usage (ROSBot ARM Cortex-A78)
```bash
# WebP encoding (bridge container):
# Quality 80-85: ~20-30% of one CPU core
# Rate limited to 6-8fps: sustainable load

# WebP decoding (YOLO container): 
# Decompression: ~5-10% of one CPU core  
# Much faster than encoding
```

#### Memory Usage
```bash
# Bridge container RAM: ~50-100MB
# Original image buffering: 640x480x3 = ~1MB per frame
# WebP buffer: ~200-300KB per compressed frame
# Total additional RAM: <150MB
```

#### Latency Analysis  
```bash
# Processing pipeline latency:
# WebP encoding: ~15-25ms (ROSBot ARM CPU)
# Network transmission: ~5-10ms (compressed vs raw)
# WebP decoding: ~5-10ms (faster than encoding)
# Total added latency: ~25-45ms

# Compared to cv_bridge crashes: ∞ latency (system broken)
# Net improvement: Functional system vs non-functional
```

---

## 🚀 Deployment Strategy

### Step 1: Build and Test WebP Bridge Locally

```bash
# Create package structure
cd /Users/mab/dev/ros_ws/src
mkdir -p webp_bridge/{webp_bridge,launch,config,test}

# Copy implementation files (from this plan)
# ... create all files as specified above ...

# Build package locally
cd /Users/mab/dev/ros_ws
colcon build --packages-select webp_bridge

# Test with recorded bag file (if available)
source install/setup.bash
ros2 launch webp_bridge webp_bridge.launch.py
```

### Step 2: Build WebP Bridge Container

```bash
# Build ARM64-compatible container
cd /Users/mab/dev/ros_ws
docker buildx build \
  --platform linux/arm64 \
  -f Dockerfile.webp_bridge \
  -t webp_bridge:rosbot .

# Test container locally (simulation)
docker run -it --rm webp_bridge:rosbot \
  ros2 run webp_bridge webp_image_bridge --help
```

### Step 3: Deploy to ROSBot

```bash
# Copy to ROSBot using AI agent helpers
rosbot_copy src/webp_bridge husarion@192.168.8.177:/home/husarion/ros2_ws/src/
rosbot_copy Dockerfile.webp_bridge husarion@192.168.8.177:/home/husarion/ros2_ws/
rosbot_copy config/webp_rosbot.yaml husarion@192.168.8.177:/home/husarion/ros2_ws/config/

# Build on ROSBot
rosbot_exec "cd ros2_ws && docker build -f Dockerfile.webp_bridge -t webp_bridge:local ."

# Update compose configuration
rosbot_exec "cd ros2_ws && docker compose down yolo_ros"
# ... update compose.yaml ...
rosbot_exec "cd ros2_ws && docker compose up -d webp_bridge"
```

### Step 4: Validate WebP Bridge Operation

```bash
# Check bridge container status
rosbot_exec "docker ps | grep webp_bridge"
rosbot_exec "docker logs webp_bridge --tail 20"

# Verify topic publishing 
rosbot_exec "ros2 topic list | grep webp"
rosbot_exec "ros2 topic hz /camera/webp_compressed"
rosbot_exec "ros2 topic bw /camera/webp_compressed"

# Check compression statistics
rosbot_exec "ros2 topic echo /webp_bridge/stats --once"
```

### Step 5: Update YOLO Container (Future Phase)

```bash
# Modify YOLO node to consume compressed images
# Update yolo_ros Dockerfile to remove cv_bridge dependency 
# Test end-to-end WebP → YOLO → detections pipeline
```

---

## 🎯 Success Metrics

### Functional Requirements ✅
- [ ] **WebP Bridge Deployment**: Container runs stably in ROSBot stack
- [ ] **Image Compression**: Converts camera images to WebP format reliably  
- [ ] **Topic Publishing**: Publishes to `/camera/webp_compressed` topic consistently
- [ ] **NumPy Independence**: No NumPy API dependencies in transmission path
- [ ] **Metadata Preservation**: Header timestamps and frame IDs maintained

### Performance Targets 📊
- [ ] **Compression Ratio**: >4x size reduction (target: 5-8x)
- [ ] **Processing Rate**: Sustained 6-8 fps on ROSBot ARM CPU
- [ ] **CPU Usage**: <30% of one CPU core for WebP encoding
- [ ] **Network Reduction**: >75% bandwidth reduction vs raw images
- [ ] **Added Latency**: <50ms total processing delay

### Integration Success 🎯  
- [ ] **Container Health**: Bridge container maintains healthy status
- [ ] **Topic Reliability**: >95% message delivery rate
- [ ] **System Stability**: No crashes or memory leaks over 1+ hour runtime  
- [ ] **Error Recovery**: Graceful handling of camera disconnects/reconnects
- [ ] **Future Readiness**: Clean interface for YOLO consumer implementation

### Diagnostic Commands 🔍
```bash
# Container status and health
rosbot_exec "docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'"
rosbot_exec "docker stats webp_bridge --no-stream"

# Topic analysis
rosbot_exec "ros2 topic hz /camera/color/image_raw"        # Input rate
rosbot_exec "ros2 topic hz /camera/webp_compressed"       # Output rate  
rosbot_exec "ros2 topic bw /camera/color/image_raw"       # Input bandwidth
rosbot_exec "ros2 topic bw /camera/webp_compressed"      # Output bandwidth

# Performance monitoring
rosbot_exec "ros2 topic echo /webp_bridge/stats --once"  # Compression stats
rosbot_exec "docker logs webp_bridge | grep 'avg compression'"  # Performance logs
```

---

## 🔄 Rollback Plan

### If WebP Bridge Fails

```bash
# Quick rollback to original configuration
rosbot_exec "docker compose down webp_bridge"
rosbot_exec "docker compose up -d yolo_ros"  # Direct connection to astra

# Restore original topic routing
# Update yolo_ros environment: CAMERA_TOPIC=/camera/color/image_raw
```

### If Performance is Inadequate  

```bash
# Adjust WebP settings for better performance
# Lower quality: webp_quality: 70
# Reduce rate: publish_rate_limit: 5.0  
# Change method: webp_method: 2 (faster)
```

---

## 📋 Implementation Checklist

### Pre-Implementation ✅
- [x] **Problem Analysis**: NumPy API incompatibility identified
- [x] **Solution Design**: WebP bridge architecture planned  
- [x] **Performance Modeling**: Expected improvements quantified
- [x] **Risk Assessment**: Rollback plan prepared

### Implementation Phase 1: Development 🛠️
- [ ] **Package Creation**: Create webp_bridge ROS 2 package
- [ ] **Core Node**: Implement WebP bridge node with sensor_msgs/CompressedImage
- [ ] **Configuration**: Create ROSBot-optimized parameter files
- [ ] **Testing**: Unit tests and compression ratio validation
- [ ] **Documentation**: Code documentation and usage examples

### Implementation Phase 2: Containerization 📦
- [ ] **Dockerfile**: Create ARM64-optimized container
- [ ] **Compose Integration**: Update compose.yaml configuration  
- [ ] **Build Process**: Successfully build container on ROSBot
- [ ] **Health Checks**: Implement container health monitoring
- [ ] **Startup Scripts**: Robust initialization and error handling

### Implementation Phase 3: Deployment 🚀  
- [ ] **ROSBot Deploy**: Deploy containers to ROSBot hardware
- [ ] **Topic Verification**: Confirm WebP topic publishing
- [ ] **Performance Testing**: Validate compression and CPU usage  
- [ ] **Integration Testing**: End-to-end camera → WebP → consumer flow
- [ ] **Long-term Stability**: 24+ hour runtime validation

### Implementation Phase 4: Optimization 📊
- [ ] **Performance Tuning**: Optimize WebP settings for ROSBot ARM
- [ ] **Bandwidth Measurement**: Confirm network traffic reduction
- [ ] **CPU Profiling**: Validate processing load within targets
- [ ] **Memory Analysis**: Ensure no memory leaks or excessive usage
- [ ] **Documentation**: Update deployment guides and troubleshooting

---

## 🎯 Next Actions

### Immediate (Today)
1. **Create Package Structure**: Set up webp_bridge ROS 2 package
2. **Implement Core Node**: WebP bridge with sensor_msgs/CompressedImage  
3. **Local Testing**: Build and test package in local environment

### Short-term (This Week)  
4. **Container Development**: Create and test WebP bridge Dockerfile
5. **ROSBot Deployment**: Deploy bridge to ROSBot and validate operation
6. **Performance Validation**: Confirm compression ratios and CPU usage

### Medium-term (Next Phase)
7. **YOLO Consumer**: Update YOLO container for WebP decompression
8. **End-to-end Testing**: Complete camera → WebP → YOLO → detections pipeline  
9. **Production Optimization**: Fine-tune for long-term stable operation

---

**Status**: Ready for immediate implementation  
**Estimated Timeline**: 2-3 days for complete WebP sender implementation  
**Success Probability**: High (leverages standard ROS message types and proven WebP compression)