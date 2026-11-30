$ErrorActionPreference = 'Stop'
function Replace-Exact([string]$path,[string]$old,[string]$new) {
    $s = [IO.File]::ReadAllText($path)
    if ([regex]::Matches($s,[regex]::Escape($old)).Count -ne 1) { throw "Patch anchor not unique: $path : $old" }
    [IO.File]::WriteAllText($path,$s.Replace($old,$new),[Text.UTF8Encoding]::new($false))
}
$hw = 'plugins/GSdx/Renderers/HW/GSRendererHW.cpp'
$hh = 'plugins/GSdx/Renderers/HW/GSRendererHW.h'
$tc = 'plugins/GSdx/Renderers/HW/GSTextureCache.cpp'
$th = 'plugins/GSdx/Renderers/HW/GSTextureCache.h'
$cfg = 'plugins/GSdx/GSdx.cpp'
Replace-Exact $hw '#include "GSRendererHW.h"' ('#include "GSRendererHW.h"' + [Environment]::NewLine + '#include "Renderers/SW/GSDrawScanline.h"' + [Environment]::NewLine + '#include "Renderers/SW/GSTextureCacheSW.h"')
Replace-Exact $hh 'class GSRendererHW : public GSRenderer' ("class GSRasterizer;"+[Environment]::NewLine+"class GSRendererHW : public GSRenderer")
Replace-Exact $hh 'void SwSpriteRender();' @'
void SwSpriteRender();
    bool PPPSwTextureDraw();
    GSRasterizer* m_ppp_rasterizer = nullptr;
    unsigned int m_ppp_texture_draws = 0;
'@
$s=[IO.File]::ReadAllText($hw)
$s=[regex]::Replace($s,'(GSRendererHW::~GSRendererHW\(\)\s*\{\s*)delete m_tc;', '$1delete m_ppp_rasterizer;'+[Environment]::NewLine+'    delete m_tc;')
if (!$s.Contains('delete m_ppp_rasterizer;')) { throw 'Destructor patch missing' }
[IO.File]::WriteAllText($hw,$s,[Text.UTF8Encoding]::new($false))
$s = [IO.File]::ReadAllText($th)
$pattern = '(?m)^(\tvoid RemovePartial\(\);)(\r?\n)'
if ([regex]::Matches($s,$pattern).Count -ne 1) { throw 'Outer texture cache declaration not unique' }
$s = [regex]::Replace($s,$pattern,'$1$2    bool PPPHasMatchingTarget(uint32 bp, uint32 bw, uint32 psm);$2')
[IO.File]::WriteAllText($th,$s,[Text.UTF8Encoding]::new($false))
$target=@'
bool GSTextureCache::PPPHasMatchingTarget(uint32 bp, uint32 bw, uint32 psm)
{
    for (auto t : m_dst[RenderTarget])
    {
        uint32 t_psm = t->m_dirty_alpha ? t->m_TEX0.PSM & ~0x1 : t->m_TEX0.PSM;
        if (GSUtil::HasSharedBits(bp, psm, t->m_TEX0.TBP0, t_psm))
            return t->m_TEX0.TBW == bw;
    }
    return false;
}

'@
Replace-Exact $tc 'void GSTextureCache::InvalidateVideoMem(GSOffset* off, const GSVector4i& rect, bool target)' ($target+'void GSTextureCache::InvalidateVideoMem(GSOffset* off, const GSVector4i& rect, bool target)')
Replace-Exact $cfg 'm_default_configuration["aa1"]' ('m_default_configuration["PPP_HybridTextures"] = "1";'+[Environment]::NewLine+'    m_default_configuration["aa1"]')
$hybrid=@'
template<uint32 primclass, uint32 tme, uint32 fst, uint32 q_div>
static void PPPConvertVertexBuffer(const GSDrawingContext* context, GSVertexSW* RESTRICT dst, const GSVertex* RESTRICT src, size_t count)
{
	// FIXME q_div wasn't added to AVX2 code path.

	#if 0//_M_SSE >= 0x501

	// TODO: something isn't right here, this makes other functions slower (split load/store? old sse code in 3rd party lib?)

	GSVector8i o2((GSVector4i)context->XYOFFSET);
	GSVector8 tsize2(GSVector4(0x10000 << context->TEX0.TW, 0x10000 << context->TEX0.TH, 1, 0));

	for(int i = (int)count; i > 0; i -= 2, src += 2, dst += 2) // ok to overflow, allocator makes sure there is one more dummy vertex
	{
		GSVector8i v0 = GSVector8i::load<true>(src[0].m);
		GSVector8i v1 = GSVector8i::load<true>(src[1].m);

		GSVector8 stcq = GSVector8::cast(v0.ac(v1));
		GSVector8i xyzuvf = v0.bd(v1);

		//GSVector8 stcq = GSVector8::load(&src[0].m[0], &src[1].m[0]);
		//GSVector8i xyzuvf = GSVector8i::load(&src[0].m[1], &src[1].m[1]);

		GSVector8i xy = xyzuvf.upl16() - o2;
		GSVector8i zf = xyzuvf.ywww().min_u32(GSVector8i::xffffff00());

		GSVector8 p = GSVector8(xy).xyxy(GSVector8(zf) + (GSVector8::m_x4f800000 & GSVector8::cast(zf.sra32(31)))) * m_pos_scale2;
		GSVector8 c = GSVector8(GSVector8i::cast(stcq).uph8().upl16() << 7);

		GSVector8 t = GSVector8::zero();

		if(tme)
		{
			if(fst)
			{
				t = GSVector8(xyzuvf.uph16() << (16 - 4));
			}
			else
			{
				t = stcq.xyww() * tsize2;
			}
		}

		if(primclass == GS_SPRITE_CLASS)
		{
			t = t.insert32<1, 3>(GSVector8::cast(xyzuvf));
		}

		GSVector8::storel(&dst[0].p, p);

		if(tme || primclass == GS_SPRITE_CLASS)
		{
			GSVector8::store<true>(&dst[0].t, t.ac(c));
		}
		else
		{
			GSVector8::storel(&dst[0].c, c);
		}

		GSVector8::storeh(&dst[1].p, p);

		if(tme || primclass == GS_SPRITE_CLASS)
		{
			GSVector8::store<true>(&dst[1].t, t.bd(c));
		}
		else
		{
			GSVector8::storeh(&dst[1].c, c);
		}
	}

	#else

	GSVector4i off = (GSVector4i)context->XYOFFSET;
	GSVector4 tsize = GSVector4(0x10000 << context->TEX0.TW, 0x10000 << context->TEX0.TH, 1, 0);

	for(int i = (int)count; i > 0; i--, src++, dst++)
	{
		GSVector4 stcq = GSVector4::load<true>(&src->m[0]); // s t rgba q

		#if _M_SSE >= 0x401

		GSVector4i xyzuvf(src->m[1]);

		GSVector4i xy = xyzuvf.upl16() - off;
		GSVector4i zf = xyzuvf.ywww().min_u32(GSVector4i::xffffff00());

		#else

		uint32 z = src->XYZ.Z;

		GSVector4i xy = GSVector4i::load((int)src->XYZ.u32[0]).upl16() - off;
		GSVector4i zf = GSVector4i((int)std::min<uint32>(z, 0xffffff00), src->FOG); // NOTE: larger values of z may roll over to 0 when converting back to uint32 later

		#endif

		dst->p = GSVector4(xy).xyxy(GSVector4(zf) + (GSVector4::m_x4f800000 & GSVector4::cast(zf.sra32(31)))) * GSVector4(1.0f / 16, 1.0f / 16, 1.0f, 128.0f);
		dst->c = GSVector4(GSVector4i::cast(stcq).zzzz().u8to32() << 7);

		GSVector4 t = GSVector4::zero();

		if(tme)
		{
			if(fst)
			{
				#if _M_SSE >= 0x401

				t = GSVector4(xyzuvf.uph16() << (16 - 4));

				#else

				t = GSVector4(GSVector4i::load(src->UV).upl16() << (16 - 4));

				#endif
			}
			else if(q_div)
			{
				// Division is required if number are huge (Pro Soccer Club)
				if(primclass == GS_SPRITE_CLASS && (i & 1) == 0)
				{
					// q(n) isn't valid, you need to take q(n+1)
					const GSVertex* next = src + 1;
					GSVector4 stcq1 = GSVector4::load<true>(&next->m[0]); // s t rgba q
					t = (stcq / stcq1.wwww()) * tsize;
				}
				else
				{
					t = (stcq / stcq.wwww()) * tsize;
				}
			}
			else
			{
				t = stcq.xyww() * tsize;
			}
		}

		if(primclass == GS_SPRITE_CLASS)
		{
			#if _M_SSE >= 0x401

			t = t.insert32<1, 3>(GSVector4::cast(xyzuvf));

			#else

			t = t.insert32<0, 3>(GSVector4::cast(GSVector4i::load(z)));

			#endif
		}

		dst->t = t;

		#if 0 //_M_SSE >= 0x501

		dst->_pad = GSVector4::zero();

		#endif
	}

	#endif
}

bool GSRendererHW::PPPSwTextureDraw()
{
    // PCSX2 #6401 inspired, restricted to the known PAL executable and
    // adapted to the PCSX2 1.6.0 SSE2 scanline renderer.
    if (m_crc != 0xDFB26142u || !theApp.GetConfigB("PPP_HybridTextures"))
        return false;
    if (!PRIM->TME || m_vt.m_primclass != GS_SPRITE_CLASS ||
        m_context->FRAME.FBW != 1 || IsMipMapActive() || !IsOpaque() ||
        m_context->TEST.DATE || m_context->FRAME.FBMSK == 0xffffffff ||
        (m_context->TEST.ZTE && (!m_context->ZBUF.ZMSK || m_context->TEST.ZTST != ZTST_ALWAYS)) ||
        m_context->FRAME.Block() == m_context->TEX0.TBP0 ||
        m_tc->PPPHasMatchingTarget(m_context->TEX0.TBP0, m_context->TEX0.TBW, m_context->TEX0.PSM))
        return false;
    if (!m_vertex.next || !m_index.tail || (m_index.tail & 1))
        return false;

    std::unique_ptr<GSTextureCacheSW::Texture> texture;
    struct Data : GSDrawScanline::SharedData
    {
        Data() { memset(&global, 0, sizeof(global)); }
        ~Data() override {
            if (global.clut) _aligned_free(global.clut);
            if (global.dimx) _aligned_free(global.dimx);
        }
    } storage;
    Data* data = &storage;
    data->primclass = GS_SPRITE_CLASS;
    data->buff = (uint8*)_aligned_malloc(sizeof(GSVertexSW) * ((m_vertex.next + 1) & ~1), 64);
    if (!data->buff) return false;
    data->vertex = (GSVertexSW*)data->buff;
    data->vertex_count = m_vertex.next;
    data->index = m_index.buff;
    data->index_count = m_index.tail;
    data->frame = m_perfmon.GetFrame();
    data->scissor = GSVector4i(m_context->scissor.in);
    data->scissor.z = std::min<int>(data->scissor.z, 64);
    data->bbox = GSVector4i(m_vt.m_min.p.floor().xyxy(m_vt.m_max.p.ceil()));
    const GSVector4i clipped = data->bbox.rintersect(data->scissor);
    if (clipped.x >= clipped.z || clipped.y >= clipped.w) return false;
    const bool q_div = ((m_vt.m_eq.q && m_vt.m_min.t.z != 1.0f) || !m_vt.m_eq.q);
    if (PRIM->FST)
        PPPConvertVertexBuffer<GS_SPRITE_CLASS, 1, 1, 0>(m_context, data->vertex, m_vertex.buff, m_vertex.next);
    else if (q_div)
        PPPConvertVertexBuffer<GS_SPRITE_CLASS, 1, 0, 1>(m_context, data->vertex, m_vertex.buff, m_vertex.next);
    else
        PPPConvertVertexBuffer<GS_SPRITE_CLASS, 1, 0, 0>(m_context, data->vertex, m_vertex.buff, m_vertex.next);

	GSScanlineGlobalData& gd = data->global;

	const GSDrawingEnvironment& env = m_env;
	const GSDrawingContext* context = m_context;
	const GS_PRIM_CLASS primclass = m_vt.m_primclass;

	gd.vm = m_mem.m_vm8;

	gd.fbr = context->offset.fb->pixel.row;
	gd.zbr = context->offset.zb->pixel.row;
	gd.fbc = context->offset.fb->pixel.col[0];
	gd.zbc = context->offset.zb->pixel.col[0];
	gd.fzbr = context->offset.fzb4->row;
	gd.fzbc = context->offset.fzb4->col;

	gd.sel.key = 0;

	gd.sel.fpsm = 3;
	gd.sel.zpsm = 3;
	gd.sel.atst = ATST_ALWAYS;
	gd.sel.tfx = TFX_NONE;
	gd.sel.ababcd = 0xff;
	gd.sel.prim = primclass;

	uint32 fm = context->FRAME.FBMSK;
	uint32 zm = context->ZBUF.ZMSK || context->TEST.ZTE == 0 ? 0xffffffff : 0;

	if(context->TEST.ZTE && context->TEST.ZTST == ZTST_NEVER)
	{
		fm = 0xffffffff;
		zm = 0xffffffff;
	}

	if(PRIM->TME)
	{
		if(GSLocalMemory::m_psm[context->TEX0.PSM].pal > 0)
		{
			m_mem.m_clut.Read32(context->TEX0, env.TEXA);
		}
	}

	if(context->TEST.ATE)
	{
		if(!TryAlphaTest(fm, zm))
		{
			gd.sel.atst = context->TEST.ATST;
			gd.sel.afail = context->TEST.AFAIL;

			gd.aref = GSVector4i((int)context->TEST.AREF);

			switch(gd.sel.atst)
			{
			case ATST_LESS:
				gd.sel.atst = ATST_LEQUAL;
				gd.aref -= GSVector4i::x00000001();
				break;
			case ATST_GREATER:
				gd.sel.atst = ATST_GEQUAL;
				gd.aref += GSVector4i::x00000001();
				break;
			}
		}
	}

	bool fwrite = fm != 0xffffffff;
	bool ftest = gd.sel.atst != ATST_ALWAYS || context->TEST.DATE && context->FRAME.PSM != PSM_PSMCT24;

	bool zwrite = zm != 0xffffffff;
	bool ztest = context->TEST.ZTE && context->TEST.ZTST > ZTST_ALWAYS;
	/*
	printf("%05x %d %05x %d %05x %d %dx%d\n",
		fwrite || ftest ? m_context->FRAME.Block() : 0xfffff, m_context->FRAME.PSM,
		zwrite || ztest ? m_context->ZBUF.Block() : 0xfffff, m_context->ZBUF.PSM,
		PRIM->TME ? m_context->TEX0.TBP0 : 0xfffff, m_context->TEX0.PSM, (int)m_context->TEX0.TW, (int)m_context->TEX0.TH);
	*/
	if(!fwrite && !zwrite) return false;

	gd.sel.fwrite = fwrite;
	gd.sel.ftest = ftest;

	if(fwrite || ftest)
	{
		gd.sel.fpsm = GSLocalMemory::m_psm[context->FRAME.PSM].fmt;

		if((primclass == GS_LINE_CLASS || primclass == GS_TRIANGLE_CLASS) && m_vt.m_eq.rgba != 0xffff)
		{
			gd.sel.iip = PRIM->IIP;
		}

		if(PRIM->TME)
		{
			gd.sel.tfx = context->TEX0.TFX;
			gd.sel.tcc = context->TEX0.TCC;
			gd.sel.fst = PRIM->FST;
			gd.sel.ltf = m_vt.IsLinear();

			if(GSLocalMemory::m_psm[context->TEX0.PSM].pal > 0)
			{
				gd.sel.tlu = 1;

				gd.clut = (uint32*)_aligned_malloc(sizeof(uint32) * 256, 32); // FIXME: might address uninitialized data of the texture (0xCD) that is not in 0-15 range for 4-bpp formats

				if (!gd.clut) return false;
                memset(gd.clut, 0, sizeof(uint32) * 256);
                memcpy(gd.clut, (const uint32*)m_mem.m_clut, sizeof(uint32) * GSLocalMemory::m_psm[context->TEX0.PSM].pal);
			}

			gd.sel.wms = context->CLAMP.WMS;
			gd.sel.wmt = context->CLAMP.WMT;

			if(gd.sel.tfx == TFX_MODULATE && gd.sel.tcc && m_vt.m_eq.rgba == 0xffff && m_vt.m_min.c.eq(GSVector4i(128)))
			{
				// modulate does not do anything when vertex color is 0x80

				gd.sel.tfx = TFX_DECAL;
			}

            // The hybrid path is limited to non-mipmapped texture draws.
            GIFRegTEX0 TEX0 = m_context->GetSizeFixedTEX0(s_n, m_vt.m_min.t.xyxy(m_vt.m_max.t), m_vt.IsLinear(), false);
            GSVector4i coverage;
            GetTextureMinMax(coverage, TEX0, context->CLAMP, gd.sel.ltf);
            texture.reset(new GSTextureCacheSW::Texture(this, 0, TEX0, env.TEXA));
            if (!texture->Update(coverage))
                return false;
            gd.tex[0] = texture->m_buff;
            gd.sel.tw = texture->m_tw - 3;
            gd.sel.fst |= (m_vt.m_eq.q || primclass == GS_SPRITE_CLASS);
            if (gd.sel.ltf && gd.sel.fst)
            {
                GSVector4 half(0x8000, 0x8000);
                for (int i = 0; i < data->vertex_count; ++i)
                {
                    GSVector4 t = data->vertex[i].t;
                    data->vertex[i].t = (t - half).xyzw(t);
                }
            }

			uint16 tw = 1u << TEX0.TW;
			uint16 th = 1u << TEX0.TH;

			switch(context->CLAMP.WMS)
			{
			case CLAMP_REPEAT:
				gd.t.min.u16[0] = gd.t.minmax.u16[0] = tw - 1;
				gd.t.max.u16[0] = gd.t.minmax.u16[2] = 0;
				gd.t.mask.u32[0] = 0xffffffff;
				break;
			case CLAMP_CLAMP:
				gd.t.min.u16[0] = gd.t.minmax.u16[0] = 0;
				gd.t.max.u16[0] = gd.t.minmax.u16[2] = tw - 1;
				gd.t.mask.u32[0] = 0;
				break;
			case CLAMP_REGION_CLAMP:
				gd.t.min.u16[0] = gd.t.minmax.u16[0] = std::min<uint16>(context->CLAMP.MINU, tw - 1);
				gd.t.max.u16[0] = gd.t.minmax.u16[2] = std::min<uint16>(context->CLAMP.MAXU, tw - 1);
				gd.t.mask.u32[0] = 0;
				break;
			case CLAMP_REGION_REPEAT:
				gd.t.min.u16[0] = gd.t.minmax.u16[0] = context->CLAMP.MINU & (tw - 1);
				gd.t.max.u16[0] = gd.t.minmax.u16[2] = context->CLAMP.MAXU & (tw - 1);
				gd.t.mask.u32[0] = 0xffffffff;
				break;
			default:
				__assume(0);
			}

			switch(context->CLAMP.WMT)
			{
			case CLAMP_REPEAT:
				gd.t.min.u16[4] = gd.t.minmax.u16[1] = th - 1;
				gd.t.max.u16[4] = gd.t.minmax.u16[3] = 0;
				gd.t.mask.u32[2] = 0xffffffff;
				break;
			case CLAMP_CLAMP:
				gd.t.min.u16[4] = gd.t.minmax.u16[1] = 0;
				gd.t.max.u16[4] = gd.t.minmax.u16[3] = th - 1;
				gd.t.mask.u32[2] = 0;
				break;
			case CLAMP_REGION_CLAMP:
				gd.t.min.u16[4] = gd.t.minmax.u16[1] = std::min<uint16>(context->CLAMP.MINV, th - 1);
				gd.t.max.u16[4] = gd.t.minmax.u16[3] = std::min<uint16>(context->CLAMP.MAXV, th - 1); // ffx anima summon scene, when the anchor appears (th = 256, maxv > 256)
				gd.t.mask.u32[2] = 0;
				break;
			case CLAMP_REGION_REPEAT:
				gd.t.min.u16[4] = gd.t.minmax.u16[1] = context->CLAMP.MINV & (th - 1); // skygunner main menu water texture 64x64, MINV = 127
				gd.t.max.u16[4] = gd.t.minmax.u16[3] = context->CLAMP.MAXV & (th - 1);
				gd.t.mask.u32[2] = 0xffffffff;
				break;
			default:
				__assume(0);
			}

			gd.t.min = gd.t.min.xxxxlh();
			gd.t.max = gd.t.max.xxxxlh();
			gd.t.mask = gd.t.mask.xxzz();
			gd.t.invmask = ~gd.t.mask;
		}

		if(PRIM->FGE)
		{
			gd.sel.fge = 1;

			gd.frb = env.FOGCOL.u32[0] & 0x00ff00ff;
			gd.fga = (env.FOGCOL.u32[0] >> 8) & 0x00ff00ff;
		}

		if(context->FRAME.PSM != PSM_PSMCT24)
		{
			gd.sel.date = context->TEST.DATE;
			gd.sel.datm = context->TEST.DATM;
		}

		if(!IsOpaque())
		{
			gd.sel.abe = PRIM->ABE;
			gd.sel.ababcd = context->ALPHA.u32[0];

			if(env.PABE.PABE)
			{
				gd.sel.pabe = 1;
			}

			if(m_aa1 && PRIM->AA1 && (primclass == GS_LINE_CLASS || primclass == GS_TRIANGLE_CLASS))
			{
				gd.sel.aa1 = 1;
			}

			gd.afix = GSVector4i((int)context->ALPHA.FIX << 7).xxzzlh();
		}

		if(gd.sel.date
		|| gd.sel.aba == 1 || gd.sel.abb == 1 || gd.sel.abc == 1 || gd.sel.abd == 1
		|| gd.sel.atst != ATST_ALWAYS && gd.sel.afail == AFAIL_RGB_ONLY
		|| gd.sel.fpsm == 0 && fm != 0 && fm != 0xffffffff
		|| gd.sel.fpsm == 1 && (fm & 0x00ffffff) != 0 && (fm & 0x00ffffff) != 0x00ffffff
		|| gd.sel.fpsm == 2 && (fm & 0x80f8f8f8) != 0 && (fm & 0x80f8f8f8) != 0x80f8f8f8)
		{
			gd.sel.rfb = 1;
		}

		gd.sel.colclamp = env.COLCLAMP.CLAMP;
		gd.sel.fba = context->FBA.FBA;

		if(env.DTHE.DTHE)
		{
			gd.sel.dthe = 1;

			gd.dimx = (GSVector4i*)_aligned_malloc(sizeof(env.dimx), 32);

			if (!gd.dimx) return false;
            memcpy(gd.dimx, env.dimx, sizeof(env.dimx));
		}
	}

	gd.sel.zwrite = zwrite;
	gd.sel.ztest = ztest;

	if(zwrite || ztest)
	{
		gd.sel.zpsm = GSLocalMemory::m_psm[context->ZBUF.PSM].fmt;
		gd.sel.ztst = ztest ? context->TEST.ZTST : (int)ZTST_ALWAYS;
		gd.sel.zoverflow = (uint32)GSVector4i(m_vt.m_max.p).z == 0x80000000U;
	}

	#if _M_SSE >= 0x501

	gd.fm = fm;
	gd.zm = zm;

	if(gd.sel.fpsm == 1)
	{
		gd.fm |= 0xff000000;
	}
	else if(gd.sel.fpsm == 2)
	{
		uint32 rb = gd.fm & 0x00f800f8;
		uint32 ga = gd.fm & 0x8000f800;

		gd.fm = (ga >> 16) | (rb >> 9) | (ga >> 6) | (rb >> 3) | 0xffff0000;
	}

	if(gd.sel.zpsm == 1)
	{
		gd.zm |= 0xff000000;
	}
	else if(gd.sel.zpsm == 2)
	{
		gd.zm |= 0xffff0000;
	}

	#else

	gd.fm = GSVector4i(fm);
	gd.zm = GSVector4i(zm);

	if(gd.sel.fpsm == 1)
	{
		gd.fm |= GSVector4i::xff000000();
	}
	else if(gd.sel.fpsm == 2)
	{
		GSVector4i rb = gd.fm & 0x00f800f8;
		GSVector4i ga = gd.fm & 0x8000f800;

		gd.fm = (ga >> 16) | (rb >> 9) | (ga >> 6) | (rb >> 3) | GSVector4i::xffff0000();
	}

	if(gd.sel.zpsm == 1)
	{
		gd.zm |= GSVector4i::xff000000();
	}
	else if(gd.sel.zpsm == 2)
	{
		gd.zm |= GSVector4i::xffff0000();
	}

	#endif

	if(gd.sel.prim == GS_SPRITE_CLASS && !gd.sel.ftest && !gd.sel.ztest && data->bbox.eq(data->bbox.rintersect(data->scissor))) // TODO: check scissor horizontally only
	{
		gd.sel.notest = 1;

		uint32 ofx = context->XYOFFSET.OFX;

		for(int i = 0, j = m_vertex.tail; i < j; i++)
		{
			#if _M_SSE >= 0x501
			if((((m_vertex.buff[i].XYZ.X - ofx) + 15) >> 4) & 7) // aligned to 8
			#else
			if((((m_vertex.buff[i].XYZ.X - ofx) + 15) >> 4) & 3) // aligned to 4
			#endif
			{
				gd.sel.notest = 0;

				break;
			}
		}
	}

	// Synchronous execution: no race between the hybrid and hardware renderer.
    if (!m_ppp_rasterizer)
        m_ppp_rasterizer = new GSRasterizer(new GSDrawScanline(), 0, 1, &m_perfmon);
    m_ppp_rasterizer->Draw(data);
    m_tc->InvalidateVideoMem(context->offset.fb, clipped);
    ++m_ppp_texture_draws;
    if (m_ppp_texture_draws == 1 || (m_ppp_texture_draws % 4096) == 0)
        printf("PPP HYBRID: %u texture sprite draws on CPU\n", m_ppp_texture_draws);
    return true;
}
'@
Replace-Exact $hw 'void GSRendererHW::Draw()' ($hybrid+[Environment]::NewLine+[Environment]::NewLine+'void GSRendererHW::Draw()')
Replace-Exact $hw 'GL_PUSH("HW Draw %d", s_n);' @'
GL_PUSH("HW Draw %d", s_n);
    if (PPPSwTextureDraw())
    {
        m_channel_shuffle = false;
        return;
    }
'@
git diff --check
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
