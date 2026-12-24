(function () {
    var selector = 'a.photo_wrap, a.sticker_wrap, a.video_file_wrap, a.animated_wrap';
    var overlay = null, contentEl = null, prevEl = null, nextEl = null;
    var items = [], current = -1;

    function isVideo(href) {
        return /\.(mp4|webm|mov|m4v|ogv)(\?.*)?$/i.test(href);
    }

    function collectItems() {
        items = [];
        var links = document.querySelectorAll(selector);
        for (var i = 0; i < links.length; i++) {
            var href = links[i].getAttribute('href');
            if (href) {
                items.push({ href: href, caption: links[i].getAttribute('data-caption') || '' });
            }
        }
    }

    function ensureOverlay() {
        if (overlay) {
            return;
        }
        overlay = document.createElement('div');
        overlay.className = 'lightbox';
        overlay.innerHTML = '<div class="lightbox_close">&times;</div>'
            + '<div class="lightbox_prev">&#8249;</div>'
            + '<div class="lightbox_next">&#8250;</div>'
            + '<div class="lightbox_content"></div>';
        document.body.appendChild(overlay);
        contentEl = overlay.querySelector('.lightbox_content');
        prevEl = overlay.querySelector('.lightbox_prev');
        nextEl = overlay.querySelector('.lightbox_next');
        overlay.addEventListener('click', function (e) {
            if (e.target === overlay || e.target === contentEl) {
                closeLightbox();
            }
        });
        overlay.querySelector('.lightbox_close').addEventListener('click', function (e) {
            e.stopPropagation();
            closeLightbox();
        });
        prevEl.addEventListener('click', function (e) {
            e.stopPropagation();
            show(current - 1);
        });
        nextEl.addEventListener('click', function (e) {
            e.stopPropagation();
            show(current + 1);
        });
    }

    function show(i) {
        if (!items.length) {
            return;
        }
        if (i < 0) {
            i = items.length - 1;
        }
        if (i >= items.length) {
            i = 0;
        }
        current = i;
        var href = items[i].href;
        var caption = items[i].caption;
        contentEl.innerHTML = '';
        var el;
        if (isVideo(href)) {
            el = document.createElement('video');
            el.controls = true;
            el.autoplay = true;
            el.loop = true;
        } else {
            el = document.createElement('img');
        }
        if (window.TGXMedia) {
            window.TGXMedia(href, function (url) {
                if (current === i) {
                    el.src = url;
                }
            });
        } else {
            el.src = href;
        }
        el.className = 'lightbox_media';
        contentEl.appendChild(el);
        if (caption) {
            var cap = document.createElement('div');
            cap.className = 'lightbox_caption';
            cap.textContent = caption;
            contentEl.appendChild(cap);
        }
        var many = items.length > 1;
        prevEl.style.display = many ? '' : 'none';
        nextEl.style.display = many ? '' : 'none';
    }

    function openLightbox(href) {
        collectItems();
        var i = -1;
        for (var k = 0; k < items.length; k++) {
            if (items[k].href === href) {
                i = k;
                break;
            }
        }
        if (i < 0) {
            items = [{ href: href, caption: '' }];
            i = 0;
        }
        ensureOverlay();
        overlay.classList.add('shown');
        document.body.style.overflow = 'hidden';
        show(i);
    }

    function closeLightbox() {
        if (!overlay) {
            return;
        }
        overlay.classList.remove('shown');
        contentEl.innerHTML = '';
        document.body.style.overflow = '';
    }

    document.addEventListener('click', function (e) {
        var target = e.target;
        var link = null;
        while (target && target !== document.body) {
            if (target.tagName === 'A' && /(photo_wrap|sticker_wrap|video_file_wrap|animated_wrap)/.test(target.className)) {
                link = target;
                break;
            }
            target = target.parentNode;
        }
        if (!link) {
            return;
        }
        var href = link.getAttribute('href');
        if (!href) {
            return;
        }
        e.preventDefault();
        openLightbox(href);
    });

    document.addEventListener('keydown', function (e) {
        if (!overlay || !overlay.classList.contains('shown')) {
            return;
        }
        if (e.key === 'Escape' || e.keyCode === 27) {
            closeLightbox();
        } else if (e.key === 'ArrowLeft' || e.keyCode === 37) {
            show(current - 1);
        } else if (e.key === 'ArrowRight' || e.keyCode === 39) {
            show(current + 1);
        }
    });

    document.addEventListener('DOMContentLoaded', function () {
        var allLinks = document.querySelectorAll('a[href]');
        for (var li = 0; li < allLinks.length; li++) {
            var lhref = allLinks[li].getAttribute('href') || '';
            if (/^(https?:|tg:|mailto:)/i.test(lhref)) {
                allLinks[li].setAttribute('target', '_blank');
                allLinks[li].setAttribute('rel', 'noopener noreferrer');
            }
        }
    });

    document.addEventListener('DOMContentLoaded', function () {
        if (!document.querySelector('.chat_page')) {
            return;
        }
        var btn = document.createElement('div');
        btn.className = 'scroll_down_btn';
        btn.innerHTML = '<div class="scroll_down_arrow"></div>';
        document.body.appendChild(btn);
        btn.addEventListener('click', function () {
            var target = document.documentElement.scrollHeight || document.body.scrollHeight;
            try {
                window.scrollTo({ top: target, behavior: 'smooth' });
            } catch (e) {
                window.scrollTo(0, target);
            }
        });
        function updateVisibility() {
            var pos = window.scrollY || document.documentElement.scrollTop || document.body.scrollTop || 0;
            var full = document.documentElement.scrollHeight || document.body.scrollHeight;
            var maxScroll = full - window.innerHeight;
            if (maxScroll - pos > 200) {
                btn.classList.add('shown');
            } else {
                btn.classList.remove('shown');
            }
        }
        window.addEventListener('scroll', updateVisibility);
        window.addEventListener('resize', updateVisibility);
        updateVisibility();
    });
})();
