from flask import Flask, Response, jsonify, make_response
from flask_cors import CORS
import json
import time
import base64
import cv2
import threading
import os
from datetime import datetime
from parking_detector import ParkingDetector
from flask import request
 


app = Flask(__name__)
CORS(app)

detector = ParkingDetector()
# A Block video detection
a_block_video_path = "Videos/A_block_video.mp4"  # Update this to your actual video path
a_block_detector = ParkingDetector(json_path='parking_slots_BlockA.json')  # Load A Block slots
a_block_video_capture = cv2.VideoCapture(a_block_video_path)

# Display settings - commented out for cloud deployment
# Uncomment the lines below for local development with GUI windows
a_block_display_enabled = False  # Set to True for local GUI display
# a_block_display_enabled = True  # Uncomment this line and comment above for GUI
a_block_display_window_active = False
a_block_stop_detection = False
a_block_data = {
    "grid": [],
    "image": "",
    "timestamp": datetime.now().isoformat(),
    "total_spots": 0,
    "occupied_spots": 0,
    "free_spots": 0,
    "detection_confidence": 0.0
}

d_block_data = {
    "grid": [],
    "image": "",
    "cctv_image": "",
    "timestamp": datetime.now().isoformat(),
    "total_spots": 0,
    "occupied_spots": 0,
    "free_spots": 0,
    "detection_confidence": 0.0
}

def a_block_video_detection_loop():
    global latest_data, a_block_stop_detection, a_block_display_enabled, a_block_display_window_active, a_block_video_capture

    while not a_block_stop_detection:
        ret, frame = a_block_video_capture.read()

        if not ret or frame is None:
            print("A Block video ended. Restarting from beginning...")
            a_block_video_capture.release()
            a_block_video_capture = cv2.VideoCapture(a_block_video_path)
            continue

        grid_data, annotated_image, detection_stats = a_block_detector.detect_cars_in_parking_slots(frame)

        # Display functionality commented out for cloud deployment
        # Uncomment the block below for local development with GUI windows
        # if a_block_display_enabled:
        #     # NOTE: This would create a second display window alongside the D Block window
        #     # Both a_block_detector.display_annotated_image() and detector.display_annotated_image()
        #     # would call cv2.imshow() simultaneously, causing duplicate windows
        #     # Disabled for cloud deployment to prevent headless environment errors
        #     a_block_display_window_active = True
        #     keep_open = a_block_detector.display_annotated_image(annotated_image, window_name="A Block CCTV Detection")
        #     if not keep_open:
        #         a_block_display_enabled = False
        #         a_block_display_window_active = False

        image_base64 = ""
        if annotated_image is not None:
            _, buffer = cv2.imencode('.jpg', annotated_image)
            image_base64 = base64.b64encode(buffer).decode('utf-8')

        with data_lock:
            a_block_data.update({
                "grid": grid_data,
                "image": image_base64,
                "timestamp": datetime.now().isoformat(),
                "total_spots": detection_stats['total_spots'],
                "occupied_spots": detection_stats['occupied_spots'],
                "free_spots": detection_stats['free_spots'],
                "detection_confidence": detection_stats.get('avg_confidence', 0.0)
    })


        time.sleep(0.03)  # simulate ~30 FPS

    # Window cleanup commented out for cloud deployment
    # Uncomment for local development with GUI windows
    # if a_block_display_window_active:
    #     cv2.destroyAllWindows()


# Remove this global variable
# latest_data = {
#     "grid": [],
#     "image": "",
#     "timestamp": datetime.now().isoformat(),
#     "total_spots": 50,
#     "occupied_spots": 0,
#     "free_spots": 50  
# }

data_lock = threading.Lock()
detection_thread = None
stop_detection = False
# Display settings - commented out for cloud deployment  
# Uncomment the lines below for local development with GUI windows
display_enabled = False  # Set to True for local GUI display
# display_enabled = True  # Uncomment this line and comment above for GUI
display_window_active = False

def continuous_detection():
    global latest_data, stop_detection, display_enabled, display_window_active
    while not stop_detection:
        try:
            cctv_grid_data, cctv_annotated_image, detection_stats = detector.detect_cars_in_parking_slots()
            grid_data, grid_image = detector.get_latest_detection()

            # Display functionality commented out for cloud deployment
            # Uncomment the block below for local development with GUI windows
            # if display_enabled and cctv_annotated_image is not None:
            #     # NOTE: This would create a display window for D Block detection
            #     # Combined with A Block display above, this causes duplicate cv2.imshow() calls
            #     # Disabled for cloud deployment to prevent headless environment errors
            #     display_window_active = True
            #     continue_display = detector.display_annotated_image(cctv_annotated_image)
            #     if not continue_display:
            #         display_enabled = False
            #         display_window_active = False
            #         print("Display window closed by user")

            image_base64 = ""
            if grid_image is not None:
                _, buffer = cv2.imencode('.jpg', grid_image)
                image_base64 = base64.b64encode(buffer).decode('utf-8')

            cctv_image_base64 = ""
            if cctv_annotated_image is not None:
                _, buffer = cv2.imencode('.jpg', cctv_annotated_image)
                cctv_image_base64 = base64.b64encode(buffer).decode('utf-8')

            with data_lock:
                d_block_data.update({
                    "grid": grid_data,
                    "image": image_base64,
                    "cctv_image": cctv_image_base64,
                    "timestamp": datetime.now().isoformat(),
                    "total_spots": detection_stats['total_spots'],
                    "occupied_spots": detection_stats['occupied_spots'],
                    "free_spots": detection_stats['free_spots'],
                    "detection_confidence": detection_stats.get('avg_confidence', 0.0)
                })


            print(f"Detection Update: {detection_stats['occupied_spots']}/{detection_stats['total_spots']} spots occupied")
        except Exception as e:
            print(f"Error in continuous detection: {e}")
        time.sleep(3)

    # Window cleanup commented out for cloud deployment  
    # Uncomment for local development with GUI windows
    # if display_window_active:
    #     cv2.destroyAllWindows()
    #     display_window_active = False

def start_background_detection():
    global detection_thread, stop_detection
    if detection_thread is None or not detection_thread.is_alive():
        stop_detection = False
        detection_thread = threading.Thread(target=continuous_detection, daemon=True)
        detection_thread.start()
        print("Background car detection started")

@app.route('/')
def index():
    return jsonify({
        "name": "Parking Occupancy API with YOLO Detection",
        "version": "2.1.0",
        "endpoints": {
            "/snapshot": "Get current parking status (GET)",
            "/stream": "Server-Sent Events stream (GET)",
            "/health": "Health check (GET)",
            "/spots": "Get parking spots configuration (GET)",
            "/detection/start": "Start real-time detection (POST)",
            "/detection/stop": "Stop real-time detection (POST)",
            "/cctv": "Get CCTV detection image (GET)",
            "/display/start": "Start image display window (POST)",
            "/display/stop": "Stop image display window (POST)",
            "/display/status": "Get display status (GET)"
        },
        "status": "running",
        "yolo_enabled": detector.yolo_model is not None,
        "display_enabled": display_enabled
    })
@app.route('/detection/start_a_block', methods=['POST'])
def start_a_block_detection():
    global a_block_stop_detection
    try:
        a_block_stop_detection = False
        threading.Thread(target=a_block_video_detection_loop, daemon=True).start()
        return jsonify({"message": "A Block video detection started", "status": "success"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500
@app.route('/detection/stop_a_block', methods=['POST'])
def stop_a_block_detection():
    global a_block_stop_detection
    try:
        a_block_stop_detection = True
        return jsonify({"message": "A Block video detection stopped", "status": "success"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

@app.route('/snapshot')
def snapshot():
    try:
        with data_lock:
            response = make_response(jsonify(d_block_data))  # Return pre-computed D Block data
            response.headers['Connection'] = 'keep-alive'
            response.headers['Content-Length'] = str(len(response.get_data()))
            return response
    except Exception as e:
        return jsonify({"error": str(e)}), 500

    
 

@app.route('/stream')
def stream():
    def generate():
        while True:
            try:
                with data_lock:
                    data = json.dumps(d_block_data)
                    yield f"data: {data}\n\n"
                time.sleep(2)
            except GeneratorExit:
                break
            except Exception as e:
                yield f"data: {json.dumps({'error': str(e), 'timestamp': datetime.now().isoformat()})}\n\n"
                time.sleep(5)
    return Response(
        generate(),
        mimetype='text/event-stream',
        headers={
            'Cache-Control': 'no-cache',
            'Connection': 'keep-alive',
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Headers': 'Cache-Control'
        }
    )

@app.route('/health')
def health():
    return jsonify({
        "status": "healthy",
        "timestamp": datetime.now().isoformat(),
        "detector_status": "active" if detector else "inactive",
        "yolo_loaded": detector.yolo_model is not None,
        "background_detection": detection_thread is not None and detection_thread.is_alive()
    })

@app.route('/spots')
def spots():
    return jsonify({
        "spots": detector.get_spots_info(),
        "total_spots": len(detector.parking_slots),
        "grid_dimensions": {
            "rows": detector.ROWS,
            "cols": detector.COLS
        }
    })



@app.route('/ablock/snapshot')
def ablock_snapshot():
    try:
        with data_lock:
            response = make_response(jsonify(a_block_data))
            response.headers['Connection'] = 'keep-alive'
            response.headers['Content-Length'] = str(len(response.get_data()))
            return response
    except Exception as e:
        return jsonify({"error": str(e)}), 500



@app.route('/detection/start', methods=['POST'])
def start_detection():
    try:
        start_background_detection()
        return jsonify({"message": "Real-time detection started", "status": "success"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

@app.route('/detection/stop', methods=['POST'])
def stop_detection_endpoint():
    global stop_detection
    try:
        stop_detection = True
        return jsonify({"message": "Real-time detection stopped", "status": "success"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

# Modify the /cctv endpoint
@app.route('/cctv')
def cctv_view():
    block_name = request.args.get('block', 'D').upper() # Default to 'D'
    
    with data_lock:
        if block_name == 'A':
            data_source = a_block_data
        elif block_name == 'D':
            data_source = d_block_data
        else:
            return jsonify({"error": "Invalid block specified. Use 'A' or 'D'."}), 400

        return jsonify({
            "cctv_image": data_source.get("cctv_image", ""),
            "timestamp": data_source.get("timestamp", ""),
            "detection_confidence": data_source.get("detection_confidence", 0.0),
            "total_spots": data_source.get("total_spots", 0),
            "occupied_spots": data_source.get("occupied_spots", 0),
            "free_spots": data_source.get("free_spots", 0),
            "path_data": data_source.get("path_data", None) # Include path_data if available
        })

@app.route('/display/start', methods=['POST'])
def start_display():
    """Start image display - commented out for cloud deployment"""
    global display_enabled
    try:
        # Display functionality commented out for cloud deployment
        # Uncomment for local development with GUI windows
        # display_enabled = True
        return jsonify({"message": "Display not available in cloud deployment", "status": "disabled"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

@app.route('/display/stop', methods=['POST'])
def stop_display():
    """Stop image display - commented out for cloud deployment"""
    global display_enabled, display_window_active
    try:
        # Display functionality commented out for cloud deployment
        # Uncomment for local development with GUI windows
        # display_enabled = False
        # if display_window_active:
        #     cv2.destroyAllWindows()
        #     display_window_active = False
        return jsonify({"message": "Display not available in cloud deployment", "status": "disabled"})
    except Exception as e:
        return jsonify({"error": str(e)}), 500

@app.route('/display/status')
def display_status():
    return jsonify({
        "display_enabled": display_enabled,
        "window_active": display_window_active,
        "timestamp": datetime.now().isoformat()
    })


if __name__ == '__main__':
    print("Starting Parking Occupancy API with YOLO Detection...")
    print("Loading YOLO model and parking slots...")

    if detector.yolo_model is not None:
        print("✓ YOLO model loaded successfully")
    else:
        print("✗ YOLO model failed to load")

    print(f"✓ Loaded {len(detector.parking_slots)} parking slots")

    # Get port from environment variable (for cloud deployment)
    port = int(os.environ.get('PORT', 5000))
    debug_mode = os.environ.get('DEBUG', 'False').lower() == 'true'

    print("\nEndpoints available:")
    print(f"  - http://localhost:{port}/")
    print(f"  - http://localhost:{port}/snapshot")
    print(f"  - http://localhost:{port}/stream")
    print(f"  - http://localhost:{port}/health")
    print(f"  - http://localhost:{port}/spots")
    print(f"  - http://localhost:{port}/detection/start")
    print(f"  - http://localhost:{port}/detection/stop")
    print(f"  - http://localhost:{port}/cctv")
    print(f"  - http://localhost:{port}/display/start")
    print(f"  - http://localhost:{port}/display/stop")
    print(f"  - http://localhost:{port}/display/status")
    

    start_background_detection()
    threading.Thread(target=a_block_video_detection_loop, daemon=True).start()  # A Block
    app.run(host='0.0.0.0', port=port, debug=debug_mode, threaded=True)
