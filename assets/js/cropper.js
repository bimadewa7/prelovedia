/**
 * Vanilla JS Canvas Image Cropper (Aspect Ratio 1:1)
 * ShopME Preloved Product CMS
 */

class ImageCropper {
  constructor(canvasElement, options = {}) {
    this.canvas = canvasElement;
    this.ctx = canvasElement.getContext('2d');
    this.image = new Image();
    this.isLoaded = false;
    this.cropSize = options.cropSize || 300; // Output square size (300x300)
    
    this.scale = 1;
    this.minScale = 0.2;
    this.maxScale = 5;
    this.offsetX = 0;
    this.offsetY = 0;
    
    this.isDragging = false;
    this.startX = 0;
    this.startY = 0;

    this.initEvents();
  }

  loadImage(fileOrUrl, onLoadedCallback) {
    this.isLoaded = false;
    this.image = new Image();
    this.image.crossOrigin = 'anonymous';

    this.image.onload = () => {
      this.isLoaded = true;
      this.resetView();
      this.draw();
      if (typeof onLoadedCallback === 'function') onLoadedCallback();
    };

    if (fileOrUrl instanceof File) {
      const reader = new FileReader();
      reader.onload = (e) => {
        this.image.src = e.target.result;
      };
      reader.readAsDataURL(fileOrUrl);
    } else {
      this.image.src = fileOrUrl;
    }
  }

  resetView() {
    if (!this.isLoaded) return;
    const cw = this.canvas.width;
    const ch = this.canvas.height;
    
    // Fit image inside canvas while maintaining aspect
    const scaleX = cw / this.image.width;
    const scaleY = ch / this.image.height;
    this.scale = Math.max(scaleX, scaleY);
    
    this.offsetX = (cw - this.image.width * this.scale) / 2;
    this.offsetY = (ch - this.image.height * this.scale) / 2;
    this.draw();
  }

  zoom(delta) {
    if (!this.isLoaded) return;
    const prevScale = this.scale;
    this.scale = Math.min(this.maxScale, Math.max(this.minScale, this.scale + delta));
    
    // Zoom toward center
    const cw = this.canvas.width;
    const ch = this.canvas.height;
    const scaleRatio = this.scale / prevScale;
    this.offsetX = cw / 2 - (cw / 2 - this.offsetX) * scaleRatio;
    this.offsetY = ch / 2 - (ch / 2 - this.offsetY) * scaleRatio;
    
    this.draw();
  }

  initEvents() {
    // Mouse events
    this.canvas.addEventListener('mousedown', (e) => {
      if (!this.isLoaded) return;
      this.isDragging = true;
      this.startX = e.clientX - this.offsetX;
      this.startY = e.clientY - this.offsetY;
    });

    window.addEventListener('mousemove', (e) => {
      if (!this.isDragging || !this.isLoaded) return;
      this.offsetX = e.clientX - this.startX;
      this.offsetY = e.clientY - this.startY;
      this.draw();
    });

    window.addEventListener('mouseup', () => {
      this.isDragging = false;
    });

    // Touch events for mobile
    this.canvas.addEventListener('touchstart', (e) => {
      if (!this.isLoaded || e.touches.length !== 1) return;
      this.isDragging = true;
      this.startX = e.touches[0].clientX - this.offsetX;
      this.startY = e.touches[0].clientY - this.offsetY;
    }, { passive: true });

    window.addEventListener('touchmove', (e) => {
      if (!this.isDragging || !this.isLoaded || e.touches.length !== 1) return;
      this.offsetX = e.touches[0].clientX - this.startX;
      this.offsetY = e.touches[0].clientY - this.startY;
      this.draw();
    }, { passive: true });

    window.addEventListener('touchend', () => {
      this.isDragging = false;
    });

    // Mouse wheel zoom
    this.canvas.addEventListener('wheel', (e) => {
      if (!this.isLoaded) return;
      e.preventDefault();
      const zoomFactor = e.deltaY < 0 ? 0.08 : -0.08;
      this.zoom(zoomFactor);
    }, { passive: false });
  }

  draw() {
    const cw = this.canvas.width;
    const ch = this.canvas.height;
    
    this.ctx.clearRect(0, 0, cw, ch);
    this.ctx.fillStyle = '#1C211F';
    this.ctx.fillRect(0, 0, cw, ch);

    if (this.isLoaded) {
      this.ctx.drawImage(
        this.image,
        this.offsetX,
        this.offsetY,
        this.image.width * this.scale,
        this.image.height * this.scale
      );
    }

    // Draw square crop mask guide
    const guideSize = Math.min(cw, ch) * 0.85;
    const guideX = (cw - guideSize) / 2;
    const guideY = (ch - guideSize) / 2;

    // Darkened overlay outside guide
    this.ctx.fillStyle = 'rgba(0, 0, 0, 0.55)';
    this.ctx.beginPath();
    this.ctx.rect(0, 0, cw, ch);
    this.ctx.rect(guideX + guideSize, guideY, -guideSize, guideSize); // Hole
    this.ctx.fill();

    // Border guide
    this.ctx.strokeStyle = '#FFFFFF';
    this.ctx.lineWidth = 2;
    this.ctx.setLineDash([6, 6]);
    this.ctx.strokeRect(guideX, guideY, guideSize, guideSize);
    this.ctx.setLineDash([]);
  }

  getCroppedBase64(format = 'image/jpeg', quality = 0.88) {
    if (!this.isLoaded) return null;

    const cw = this.canvas.width;
    const ch = this.canvas.height;
    const guideSize = Math.min(cw, ch) * 0.85;
    const guideX = (cw - guideSize) / 2;
    const guideY = (ch - guideSize) / 2;

    // Calculate source coordinates in image space
    const srcX = (guideX - this.offsetX) / this.scale;
    const srcY = (guideY - this.offsetY) / this.scale;
    const srcSize = guideSize / this.scale;

    // Output canvas
    const outCanvas = document.createElement('canvas');
    outCanvas.width = this.cropSize;
    outCanvas.height = this.cropSize;
    const outCtx = outCanvas.getContext('2d');

    outCtx.drawImage(
      this.image,
      srcX, srcY, srcSize, srcSize,
      0, 0, this.cropSize, this.cropSize
    );

    return outCanvas.toDataURL(format, quality);
  }
}

window.ImageCropper = ImageCropper;
