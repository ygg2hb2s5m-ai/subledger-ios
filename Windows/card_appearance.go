package main

import (
	"bytes"
	"image/color"
	"image/jpeg"
	"math"
)

const (
	maxCardImageBytes = 160 * 1024
	maxCardImageSide  = 1280
)

type CardAppearance struct {
	Preset         *string  `json:"preset,omitempty"`
	ImageData      []byte   `json:"imageData,omitempty"`
	Zoom           *float64 `json:"zoom,omitempty"`
	PanX           *float64 `json:"panX,omitempty"`
	PanY           *float64 `json:"panY,omitempty"`
	Rotation       *float64 `json:"rotation,omitempty"`
	Brightness     *float64 `json:"brightness,omitempty"`
	Contrast       *float64 `json:"contrast,omitempty"`
	Saturation     *float64 `json:"saturation,omitempty"`
	Blur           *float64 `json:"blur,omitempty"`
	Overlay        *string  `json:"overlay,omitempty"`
	OverlayOpacity *float64 `json:"overlayOpacity,omitempty"`
	TextTone       *string  `json:"textTone,omitempty"`
}

func validCardPreset(id string) bool {
	if len(id) == 0 || len(id) > 64 {
		return false
	}
	for _, b := range []byte(id) {
		if (b < 'a' || b > 'z') && (b < '0' || b > '9') && b != '-' {
			return false
		}
	}
	return true
}

func (look *CardAppearance) valid() bool {
	if look == nil {
		return true
	}
	if (look.Preset != nil && !validCardPreset(*look.Preset)) ||
		!optionalOption(look.Overlay, "dark", "light") || !optionalOption(look.TextTone, "auto", "light", "dark") {
		return false
	}
	bounds := []struct {
		value *float64
		min   float64
		max   float64
	}{
		{look.Zoom, 1, 3}, {look.PanX, -1, 1}, {look.PanY, -1, 1}, {look.Rotation, -180, 180},
		{look.Brightness, -0.35, 0.35}, {look.Contrast, 0.7, 1.4}, {look.Saturation, 0, 1.6},
		{look.Blur, 0, 12}, {look.OverlayOpacity, 0, 0.8},
	}
	for _, control := range bounds {
		if control.value != nil && (math.IsNaN(*control.value) || *control.value < control.min || *control.value > control.max) {
			return false
		}
	}
	if look.ImageData == nil {
		return true
	}
	data := look.ImageData
	if len(data) < 12 || len(data) > maxCardImageBytes || !bytes.HasSuffix(data, []byte{0xff, 0xd9}) {
		return false
	}
	info, err := jpeg.DecodeConfig(bytes.NewReader(data))
	return err == nil && (info.ColorModel == color.YCbCrModel || info.ColorModel == color.GrayModel) &&
		info.Width >= 1 && info.Width <= maxCardImageSide && info.Height >= 1 && info.Height <= maxCardImageSide
}
