macro_rules! words {
    ($type:ident { $($case:ident $word:literal)* }) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum $type {
            $($case,)*
        }

        impl $type {
            pub fn of(word: &[u8]) -> Option<Self> {
                match word {
                    $($word => Some(Self::$case),)*
                    _ => None,
                }
            }

            pub fn word(self) -> &'static [u8] {
                match self {
                    $(Self::$case => $word,)*
                }
            }
        }
    };
}

words! {
    Name {
        Color b"color"
        Fill b"fill"
        Stroke b"stroke"
        FillOpacity b"fill-opacity"
        StrokeOpacity b"stroke-opacity"
        StrokeWidth b"stroke-width"
        StrokeMiterLimit b"stroke-miterlimit"
        StrokeLineCap b"stroke-linecap"
        StrokeLineJoin b"stroke-linejoin"
        StrokeDashOffset b"stroke-dashoffset"
        StrokeDashArray b"stroke-dasharray"
        FillRule b"fill-rule"
        ClipRule b"clip-rule"
        Visibility b"visibility"
        PaintOrder b"paint-order"
        Opacity b"opacity"
        Animation b"animation"
        Display b"display"
        Overflow b"overflow"
        Background b"background"
        BackgroundColor b"background-color"
        ClipPath b"clip-path"
        Mask b"mask"
        Filter b"filter"
        MixBlendMode b"mix-blend-mode"
        Isolation b"isolation"
        FloodColor b"flood-color"
        FloodOpacity b"flood-opacity"
        ColorInterpolationFilters b"color-interpolation-filters"
        ImageRendering b"image-rendering"
        MaskType b"mask-type"
        Transform b"transform"
        TransformOrigin b"transform-origin"
        VectorEffect b"vector-effect"
        StopColor b"stop-color"
        StopOpacity b"stop-opacity"
        Font b"font"
        FontSize b"font-size"
        FontFamily b"font-family"
        FontWeight b"font-weight"
        FontStyle b"font-style"
        TextAnchor b"text-anchor"
        TextAlign b"text-align"
        LineHeight b"line-height"
        LetterSpacing b"letter-spacing"
        WordSpacing b"word-spacing"
        DominantBaseline b"dominant-baseline"
        AlignmentBaseline b"alignment-baseline"
        BaselineShift b"baseline-shift"
        XmlSpace b"xml:space"
        WhiteSpace b"white-space"
        Direction b"direction"
        WritingMode b"writing-mode"
        CssTranslate b"css translate"
        CssRotate b"css rotate"
        CssScale b"css scale"
        TextDecoration b"text-decoration"
        AnimationName b"animation-name"
        Marker b"marker"
        MarkerStart b"marker-start"
        MarkerMid b"marker-mid"
        MarkerEnd b"marker-end"
        Variable b"css variable"
        Id b"id"
        Class b"class"
        Style b"style"
        Href b"href"
        XlinkHref b"xlink:href"
        RequiredExtensions b"requiredExtensions"
        SystemLanguage b"systemLanguage"
        ViewBox b"viewBox"
        PreserveAspectRatio b"preserveAspectRatio"
        Width b"width"
        Height b"height"
        X b"x"
        Y b"y"
        D b"d"
        PathLength b"pathLength"
        Points b"points"
        R b"r"
        Rx b"rx"
        Ry b"ry"
        Cx b"cx"
        Cy b"cy"
        X1 b"x1"
        Y1 b"y1"
        X2 b"x2"
        Y2 b"y2"
        Fx b"fx"
        Fy b"fy"
        Fr b"fr"
        Dx b"dx"
        Dy b"dy"
        Rotate b"rotate"
        TextLength b"textLength"
        StartOffset b"startOffset"
        LengthAdjust b"lengthAdjust"
        Offset b"offset"
        GradientUnits b"gradientUnits"
        GradientTransform b"gradientTransform"
        SpreadMethod b"spreadMethod"
        PatternUnits b"patternUnits"
        PatternContentUnits b"patternContentUnits"
        PatternTransform b"patternTransform"
        ClipPathUnits b"clipPathUnits"
        MaskUnits b"maskUnits"
        MaskContentUnits b"maskContentUnits"
        MarkerUnits b"markerUnits"
        MarkerWidth b"markerWidth"
        MarkerHeight b"markerHeight"
        RefX b"refX"
        RefY b"refY"
        Orient b"orient"
        FilterUnits b"filterUnits"
        PrimitiveUnits b"primitiveUnits"
        In b"in"
        In2 b"in2"
        Result b"result"
        Mode b"mode"
        Operator b"operator"
        Type b"type"
        Values b"values"
        Radius b"radius"
        StdDeviation b"stdDeviation"
        TableValues b"tableValues"
        Slope b"slope"
        Intercept b"intercept"
        Amplitude b"amplitude"
        Exponent b"exponent"
        K1 b"k1"
        K2 b"k2"
        K3 b"k3"
        K4 b"k4"
        BaseFrequency b"baseFrequency"
        NumOctaves b"numOctaves"
        Seed b"seed"
        StitchTiles b"stitchTiles"
    }
}

impl Name {
    pub fn is_of_a_look(self) -> bool {
        self as u8 <= Self::MarkerEnd as u8
    }

    pub fn is_of_a_shape(self) -> bool {
        matches!(self, Self::Width | Self::Height | Self::X | Self::Y | Self::R | Self::Rx | Self::Ry | Self::Cx | Self::Cy)
    }

    pub fn is_only_a_style(self) -> bool {
        matches!(
            self,
            Self::Font | Self::Marker | Self::Background | Self::BackgroundColor | Self::TextAlign | Self::LineHeight
        )
    }
}

words! {
    Kind {
        Unknown b""
        Path b"path"
        Rect b"rect"
        Circle b"circle"
        Ellipse b"ellipse"
        Line b"line"
        Polyline b"polyline"
        Polygon b"polygon"
        Image b"image"
        Text b"text"
        Group b"g"
        Use b"use"
        Svg b"svg"
        Anchor b"a"
        Switch b"switch"
        Tspan b"tspan"
        TextPath b"textPath"
        Symbol b"symbol"
        Style b"style"
        ClipPath b"clipPath"
        Mask b"mask"
        Marker b"marker"
        Pattern b"pattern"
        Filter b"filter"
        ForeignObject b"foreignObject"
        Div b"div"
        Paragraph b"p"
        Span b"span"
        Break b"br"
        Bold b"b"
        Strong b"strong"
        Italic b"i"
        Emphasis b"em"
        LinearGradient b"linearGradient"
        RadialGradient b"radialGradient"
        Stop b"stop"
        GaussianBlur b"feGaussianBlur"
        Offset b"feOffset"
        Flood b"feFlood"
        Merge b"feMerge"
        MergeNode b"feMergeNode"
        Tile b"feTile"
        Blend b"feBlend"
        Composite b"feComposite"
        Morphology b"feMorphology"
        ColorMatrix b"feColorMatrix"
        ComponentTransfer b"feComponentTransfer"
        RedLevels b"feFuncR"
        GreenLevels b"feFuncG"
        BlueLevels b"feFuncB"
        AlphaLevels b"feFuncA"
        DropShadow b"feDropShadow"
        Turbulence b"feTurbulence"
        EffectImage b"feImage"
        DisplacementMap b"feDisplacementMap"
        ConvolveMatrix b"feConvolveMatrix"
        DiffuseLighting b"feDiffuseLighting"
        SpecularLighting b"feSpecularLighting"
        Characters b"#text"
    }
}

impl Kind {
    pub fn is_shape(self) -> bool {
        (Self::Path as u8..=Self::Polygon as u8).contains(&(self as u8))
    }

    pub fn is_drawn(self) -> bool {
        (Self::Path as u8..=Self::Switch as u8).contains(&(self as u8))
    }

    pub fn is_text(self) -> bool {
        matches!(self, Self::Text | Self::ForeignObject)
    }

    pub fn is_html_span(self) -> bool {
        matches!(
            self,
            Self::Div
                | Self::Paragraph
                | Self::Span
                | Self::Anchor
                | Self::Bold
                | Self::Strong
                | Self::Italic
                | Self::Emphasis
        )
    }
}

words! {
    Blend {
        Normal b"normal"
        Multiply b"multiply"
        Screen b"screen"
        Overlay b"overlay"
        Darken b"darken"
        Lighten b"lighten"
        Dodge b"color-dodge"
        Burn b"color-burn"
        Hard b"hard-light"
        Soft b"soft-light"
        Difference b"difference"
        Exclusion b"exclusion"
        Hue b"hue"
        Saturation b"saturation"
        Color b"color"
        Luminosity b"luminosity"
    }
}

impl Blend {
    pub fn mode(self) -> path_raster::Blend {
        use path_raster::Blend as Mode;
        match self {
            Self::Normal => Mode::Normal,
            Self::Multiply => Mode::Multiply,
            Self::Screen => Mode::Screen,
            Self::Overlay => Mode::Overlay,
            Self::Darken => Mode::Darken,
            Self::Lighten => Mode::Lighten,
            Self::Dodge => Mode::Dodge,
            Self::Burn => Mode::Burn,
            Self::Hard => Mode::HardLight,
            Self::Soft => Mode::SoftLight,
            Self::Difference => Mode::Difference,
            Self::Exclusion => Mode::Exclusion,
            Self::Hue => Mode::Hue,
            Self::Saturation => Mode::Saturation,
            Self::Color => Mode::Color,
            Self::Luminosity => Mode::Luminosity,
        }
    }
}
