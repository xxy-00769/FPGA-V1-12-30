"""Build the project's Chinese naming reference without changing RTL."""

import argparse
from pathlib import Path

from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "docs" / "双摄系统命名与术语对应表_v1.0.docx"


def font_settings(style, size, bold=False):
    style.font.name = "Times New Roman"
    style.font.size = Pt(size)
    style.font.bold = bold
    style.font.color.rgb = RGBColor(0, 0, 0)
    fonts = style.element.get_or_add_rPr().get_or_add_rFonts()
    for key in ("asciiTheme", "hAnsiTheme", "eastAsiaTheme", "cstheme"):
        fonts.attrib.pop(qn("w:" + key), None)
    fonts.set(qn("w:ascii"), "Times New Roman")
    fonts.set(qn("w:hAnsi"), "Times New Roman")
    fonts.set(qn("w:eastAsia"), "SimSun")


def paragraph(text, style=None):
    return doc.add_paragraph(text, style)


def heading(text):
    doc.add_heading(text, level=1)


def table(headers, rows, widths):
    result = doc.add_table(rows=1, cols=len(headers))
    result.alignment = WD_TABLE_ALIGNMENT.CENTER
    result.autofit = False
    for col, width in zip(result.columns, widths):
        col.width = Inches(width)
    for cell, width, text in zip(result.rows[0].cells, widths, headers):
        cell.width = Inches(width)
        cell.text = text
    repeat = OxmlElement("w:tblHeader")
    result.rows[0]._tr.get_or_add_trPr().append(repeat)
    for values in rows:
        cells = result.add_row().cells
        for cell, width, text in zip(cells, widths, values):
            cell.width = Inches(width)
            cell.text = text
    props = result._tbl.tblPr
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        border = OxmlElement("w:" + edge)
        for key, value in (("val", "single"), ("sz", "4"), ("color", "D9D9D9")):
            border.set(qn("w:" + key), value)
        borders.append(border)
    props.append(borders)
    margins = OxmlElement("w:tblCellMar")
    for edge, value in (("top", "75"), ("bottom", "75"), ("left", "95"), ("right", "95")):
        item = OxmlElement("w:" + edge)
        item.set(qn("w:w"), value)
        item.set(qn("w:type"), "dxa")
        margins.append(item)
    props.append(margins)
    for row_index, row in enumerate(result.rows):
        no_split = OxmlElement("w:cantSplit")
        row._tr.get_or_add_trPr().append(no_split)
        for cell in row.cells:
            cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.TOP
            if row_index == 0:
                fill = OxmlElement("w:shd")
                fill.set(qn("w:fill"), "E8ECF0")
                cell._tc.get_or_add_tcPr().append(fill)
            for p in cell.paragraphs:
                p.style = doc.styles["Table Text"]
                p.paragraph_format.keep_with_next = row_index == 0
                for run in p.runs:
                    run.bold = row_index == 0
    return result


doc = Document()
section = doc.sections[0]
section.page_width = Inches(8.5)
section.page_height = Inches(11)
section.top_margin = section.bottom_margin = Inches(1)
section.left_margin = section.right_margin = Inches(1)
section.header_distance = section.footer_distance = Inches(0.45)

for name, size, bold in (
    ("Normal", 12, False),
    ("Title", 18, True),
    ("Heading 1", 15, True),
    ("Heading 2", 13, True),
    ("Header", 9, False),
    ("Footer", 9, False),
):
    font_settings(doc.styles[name], size, bold)
normal = doc.styles["Normal"].paragraph_format
normal.line_spacing = 1.1
normal.space_before = Pt(0)
normal.space_after = Pt(6)
for name in ("Heading 1", "Heading 2"):
    fmt = doc.styles[name].paragraph_format
    fmt.space_before = Pt(12)
    fmt.space_after = Pt(6)
    fmt.keep_with_next = True
doc.styles["Title"].paragraph_format.space_after = Pt(9)
for border in doc.styles["Title"].element.xpath("./w:pPr/w:pBdr/w:bottom"):
    border.set(qn("w:val"), "nil")
table_style = doc.styles.add_style("Table Text", 1)
table_style.base_style = doc.styles["Normal"]
font_settings(table_style, 11)
table_style.paragraph_format.space_after = Pt(2)
table_style.paragraph_format.line_spacing = 1.05

doc.core_properties.title = "双摄辅助驾驶系统命名与术语对应表"
doc.core_properties.subject = "统一 FPGA、ARM、协议与显示命名"
doc.core_properties.author = ""
doc.core_properties.keywords = "FPGA, ARM, CAM0, CAM1, 命名, 术语"

section.header.paragraphs[0].text = "前后双摄像头辅助驾驶预警系统"
footer = section.footer.paragraphs[0]
footer.add_run("命名基线 v1.0")
tab = OxmlElement("w:ptab")
for key, value in (("alignment", "right"), ("relativeTo", "margin"), ("leader", "none")):
    tab.set(qn("w:" + key), value)
footer.add_run()._r.append(tab)
footer.add_run("第 ")
field = OxmlElement("w:fldSimple")
field.set(qn("w:instr"), "PAGE")
footer._p.append(field)
footer.add_run(" 页")

doc.add_heading("双摄系统命名与术语对应表", 0)
paragraph("版本 v1.0    日期 2026-12-19    用途：开发对照与后续报告")
paragraph(
    "本表固定前后摄像头的身份和主要术语，使 FPGA、ARM、通信协议及屏幕文字使用同一套含义。"
    "这里的逻辑模块名是命名约定，不表示新工程已经实现，也不要求直接重命名旧 RTL 文件。"
)

heading("1 适用范围与命名规则")
paragraph(
    "新工程统一放在 D:\\FPGA_ARM\\FPGA_v1；FPGA_V3.1 只读参考。"
    "当前保留两路真实摄像头及 HDMI 输出，功能暂沿用旧版中适用的显示、处理、按键与诊断；"
    "不引入网络视频源、HDMI 输入视频源或四路拼接。ARM 开发暂缓。"
)
paragraph(
    "摄像头身份为固定项；显示布局和性能参数为当前目标或暂定项。两路采集以 1280×720、"
    "不低于 30fps 为目标；输出目标为 1920×1080，刷新率暂沿用旧版 60Hz 工作配置，待验证。"
    "前画面 1280×720、后画面 640×360 为暂定布局，位置尚未冻结。上述均非实测结论。"
)
paragraph(
    "命名形式：摄像头及枚举用大写，如 CAM0、FRONT；逻辑模块和字段用小写加下划线，"
    "如 frame_store、camera_id；报告首次出现时写中文全称并附英文或缩写。"
    "文中“预留”表示未接入，“测试”表示非真实识别结果。"
)

heading("2 摄像头与显示身份固定表")
table(
    ["统一名称", "固定含义", "各层对应关系"],
    [
        ("CAM0 / FRONT", "前摄像头；逻辑编号 camera_id=0。", "FPGA：cam0；ARM 与协议：0；屏幕：前摄 / FRONT。"),
        ("CAM1 / REAR", "后摄像头；逻辑编号 camera_id=1。", "FPGA：cam1；ARM 与协议：1；屏幕：后摄 / REAR。"),
        ("cmos1_*", "旧顶层中对应 CAM0 的板级信号。", "名称中的 1 不代表 camera_id=1；沿原引脚连接核查。"),
        ("cmos2_*", "旧顶层中对应 CAM1 的板级信号。", "名称中的 2 不代表第三路摄像头。"),
        ("front_view / rear_view", "显示区，不是新的摄像头编号。", "front_view 绑定 CAM0；rear_view 绑定 CAM1；移动窗口不交换身份。"),
        ("LEFT / RIGHT", "旧四路工程中的历史显示名称。", "新系统不再用其标记两摄；旧 LEFT=CAM0、RIGHT=CAM1，仅作对照。"),
    ],
    [1.5, 2.15, 2.85],
)
paragraph(
    "特别注意：旧工程的 FRONT 曾指网络视频、REAR 曾指 HDMI 输入，不能继承该语义。"
    "camera_id 的 0/1 是本项目统一逻辑编号；线上字段的位宽、字节序和编码格式另行定义。"
)

heading("3 FPGA 与 ARM 的主要模块")
table(
    ["统一逻辑名", "中文名称", "职责与边界"],
    [
        ("camera_init", "摄像头初始化", "FPGA：配置与读回寄存器，检查传感器标识、应答和初始化状态；每路独立。"),
        ("camera_capture", "摄像头采集", "FPGA：接收 DVP 数据、组装像素、对齐行帧同步，检查帧尺寸及字节异常。"),
        ("clock_reset_cdc", "时钟、复位与跨域", "FPGA：时钟产生、各域复位释放、像素/事件/控制/统计跨域；不假设双摄同步。"),
        ("frame_store", "DDR 帧缓存", "FPGA：按摄像头分区存储、突发读写与仲裁；只发布完整有效帧。"),
        ("buffer_owner", "缓冲区所有权管理", "FPGA：管理写入中、待显示、显示中等状态；在安全边界切换，避免覆盖正在读取的帧。"),
        ("video_preprocess", "必要图像预处理", "FPGA：按需缩放、像素格式或色彩空间转换；旧处理模式按阶段评估，不等于识别算法。"),
        ("video_compositor", "双画面组合", "FPGA：将前后画面及状态区组合到同一输出画布；保持摄像头身份不变。"),
        ("display_output", "显示输出链路", "FPGA：MS7210 配置、输出时序及像素同步对齐；HDMI 为输出，不是第三路视频源。"),
        ("osd_overlay", "屏幕信息叠加", "FPGA：绘制检测框、类别和状态；处理坐标映射、裁剪、优先级及帧边界更新。"),
        ("arm_link", "ARM 通信边界", "FPGA/ARM 两端：预留图像或 ROI 发送及结果接收；物理接口与线上格式待定。"),
        ("perception / warning_decision", "感知识别 / 预警决策", "后续 ARM：红绿灯、车道线虚实线、行人等识别及预警决策；后车超车意图规则待定。"),
        ("control_status", "配置、按键与诊断", "FPGA：按键、配置、分路计数、异常状态；不把测试输入显示为真实识别。"),
    ],
    [1.8, 1.45, 3.25],
)
paragraph(
    "复用线索：camera_init 对照 cam_ov5640_config/table 与旧 reg_config；camera_capture 对照 "
    "cmos_8_16bit、cam3660_dvp；frame_store/buffer_owner 对照 fram_buf、dual_ddr_arbiter、"
    "frame_buffer_owner、m3_front_owner；display_output 对照 hdmi_tx_config、m31_timing；"
    "control_status 对照 m3_keys、video_capture_status。均需重新验证，不能仅按文件名判断功能。"
)

heading("4 协议与结果的主要字段")
paragraph(
    "本节固定字段的逻辑含义，不是可直接收发的二进制协议。传输接口、字段位宽、字节序、"
    "报文校验、分包与重传方式尚未确定。FRAME、ROI、RESULT、STATUS 是消息类别名称，不分配数字码。"
)
table(
    ["字段或类别", "中文含义", "统一口径"],
    [
        ("message_type", "消息类别", "FRAME：图像帧；ROI：局部图像；RESULT：检测与预警结果；STATUS：设备状态。"),
        ("camera_id", "摄像头编号", "0=CAM0=前摄；1=CAM1=后摄。不用窗口位置或旧 LEFT/RIGHT 代替。"),
        ("stream_epoch", "视频流会话标识", "区分复位/重新初始化后的流；与 camera_id、frame_id 联合匹配，防止旧结果误配。"),
        ("frame_id", "源图像帧编号", "每路独立；结果必须带回所依据的帧编号。采集后即使丢帧，也不重编号掩盖丢失。"),
        ("image_width / image_height\npixel_format", "源图像宽高 / 像素格式", "宽高单位为像素；RGB565 为当前沿用格式。字段描述源数据，不描述显示窗口大小。"),
        ("roi_x / roi_y\nroi_width / roi_height", "感兴趣区域的位置和尺寸", "描述原图中的局部矩形；不改变 camera_id 和 frame_id。ROI 图像随报文携带原图定位信息。"),
        ("bbox_x / bbox_y\nbbox_width / bbox_height", "检测框位置和尺寸", "结果统一使用原始摄像头图像的像素坐标；ARM 对 ROI 推理后先换回原图坐标。"),
        ("class_id / confidence", "类别编号 / 置信度", "类别字典、数值编码、置信度量纲与范围后续确定；置信度不是准确率，也不是预警阈值。"),
        ("warning_level", "预警等级", "由 ARM 输出的决策结果；等级集合、数字编码及触发规则待定，FPGA 不自行推断。"),
        ("result_valid", "结果有效标志", "有效不等于存在危险；“无目标”和“结果无效”必须能区分，目标数量表达方式后续确定。"),
        ("result_origin", "结果来源", "TEST：明确标注的测试数据；ARM：ARM 通路结果。来源于 ARM 本身不证明识别准确。"),
        ("result_age_ms\nresult_timeout_ms", "结果年龄 / 过期时限", "用于判断是否过期；计时起点、时间基准和阈值待定。不能直接相减未同步的 FPGA/ARM 时钟。"),
    ],
    [1.85, 1.55, 3.1],
)
paragraph(
    "坐标约定：原图左上角为 (0,0)，x 向右、y 向下；宽高表示覆盖的像素数量，"
    "矩形采用 [x,x+width)、[y,y+height) 的半开区间。FPGA 再将原图坐标映射到对应显示区，"
    "执行缩放、偏移和裁剪；输入越界或尺寸无效的结果不得直接绘制。"
)
paragraph(
    "结果绑定：每个显示周期使用一致的结果快照，不在半帧中途混用。"
    "frame_id 用于追溯推理依据；是否要求结果与当前显示帧完全一致，或允许一定年龄差，"
    "留待时延策略确定。结果无效、会话不匹配或过期时撤销相应预警叠加。"
)

heading("5 显示名称与统计口径")
table(
    ["统一名称", "屏幕中文", "含义或使用规则"],
    [
        ("FRONT / REAR / DUAL", "前摄 / 后摄 / 双摄", "前、后单画面和双画面模式；DUAL 不代表两路曝光同步。"),
        ("TEST", "测试", "使用测试结果或测试图像时显著标注，不写“真实识别成功”。"),
        ("ARM_NOT_CONNECTED", "ARM 未接入", "通信尚未接入或连接未建立，不等于摄像头故障。"),
        ("CAMERA_OFFLINE", "摄像头断流", "对应摄像头未持续提供有效图像；与初始化失败分别诊断。"),
        ("DDR_NOT_READY", "DDR 未就绪", "校准或存储链路尚未可用，不显示未初始化存储数据。"),
        ("DISPLAY_UNDERFLOW", "显示欠载", "读取数据未及时到达；不得把无效像素当作正常画面。"),
        ("RESULT_EXPIRED", "结果已过期", "超过确认的有效期，撤销相应旧预警；时限数值尚未确定。"),
    ],
    [1.95, 1.35, 3.2],
)
table(
    ["统计名称", "统一英文", "不可混用的含义"],
    [
        ("采集帧率", "capture_fps", "每路摄像头采集边界计数/观测时长；异常帧另计，不能当完整有效帧发布率。"),
        ("DDR 完整帧发布率", "publish_fps", "每路完成写入且有效的帧发布数/观测时长。"),
        ("画面不同帧更新率", "display_update_fps", "每路实际完整显示的新源帧数/观测时长；重复显示同一帧不重复计数。"),
        ("屏幕刷新率", "display_refresh_hz", "整个输出时序每秒刷新的次数；例如 60Hz 不等于摄像头有 60 个新帧。"),
        ("ARM 推理帧率", "inference_fps", "后续 ARM 每秒完成推理的图像数，按摄像头和统计范围说明。"),
        ("丢帧 / 异常帧", "dropped_frames / invalid_frames", "分别记录未接纳/未保留的帧及检测不合格的帧；按原因区分，避免重复累计为同一指标。"),
    ],
    [1.45, 1.95, 3.1],
)
paragraph(
    "报告以上速率时同时给出摄像头编号、统计时间窗及测试条件。"
    "端到端时延记为 end_to_end_latency_ms，测量起止点和跨设备计时方法后续明确，暂不填写上限或实测值。"
)

heading("6 主要英文术语速查")
table(
    ["术语", "中文", "在本项目中的主要意思"],
    [
        ("FPGA", "现场可编程门阵列", "承担视频采集、缓存、组合、叠加、数据传输及状态监测。"),
        ("ARM", "ARM 处理器端", "后续运行感知识别与预警决策；Orange Pi 5 为暂定平台。"),
        ("RTL", "寄存器传输级", "描述硬件时序与数据通路的代码层次，不是软件逐行运行过程。"),
        ("DVP / SCCB", "并行视频接口 / 摄像头控制总线", "DVP 传像素与同步信号；SCCB 用于摄像头寄存器配置与读回。"),
        ("PCLK / XCLK", "像素接口时钟 / 摄像头参考时钟", "PCLK 用于采样输出数据；XCLK 给传感器作参考，二者不能混称。"),
        ("VSYNC / HREF / DE", "帧同步 / 行参考 / 数据有效", "标识帧边界与有效数据区；极性、时序和采样关系依实际接口核实。"),
        ("PLL / CDC", "锁相环 / 跨时钟域", "PLL 产生所需时钟；CDC 处理不同时钟域之间的信息传递。"),
        ("FIFO", "先进先出队列", "按先入先出顺序暂存数据；满时可能溢出，空时读取可能欠载。"),
        ("DDR3 / Burst", "双倍数据率存储器 / 突发传输", "DDR3 存放图像帧；Burst 是一次命令连续传送多个数据拍。"),
        ("Buffer / Owner", "缓冲区 / 所有权管理者", "Buffer 是存储槽位；Owner 决定谁可写、谁可读以及何时释放。"),
        ("RGB565 / RGB888", "两种 RGB 像素格式", "RGB565 每像素 16 位，RGB888 每像素 24 位；名称不是分辨率。"),
        ("ROI / BBox", "感兴趣区域 / 目标框", "ROI 是送去处理的局部图像；BBox 是结果中的矩形位置，不是图像数据。"),
        ("OSD", "屏幕信息叠加", "在视频上叠加文字、状态或检测框，不负责产生真实识别结果。"),
        ("HDMI / MS7210", "显示接口 / 板上发送芯片", "FPGA 输出像素及时序，经 MS7210 送往 HDMI 显示器。"),
        ("Frame / Pixel / SOF", "帧 / 像素 / 帧开始事件", "一帧由像素组成；SOF 用作帧边界事件，不等同于整帧已写完。"),
        ("FPS / Hz / Latency", "帧率 / 频率 / 时延", "FPS 需说明在哪个处理阶段计数；Hz 表示频率；Latency 表示起止事件的时间差。"),
    ],
    [1.6, 1.75, 3.15],
)

heading("7 报告中的推荐表述")
paragraph(
    "架构表述：“本系统以 FPGA 完成前后双摄视频采集、完整帧缓存、必要预处理、"
    "双画面组合与 OSD 叠加，后续由 ARM 完成感知识别及预警决策。”"
)
paragraph(
    "身份表述：“前摄统一记为 CAM0（camera_id=0），后摄统一记为 CAM1（camera_id=1），"
    "该编号贯穿硬件数据通路、ARM 输入输出、协议字段及显示标识。”"
)
paragraph(
    "验证表述：“采集帧率、DDR 完整帧发布率、画面不同帧更新率、显示刷新率与 ARM 推理帧率"
    "分别统计。综合、映射通过不代表功能、时序或板级验证通过；测试结果不作为真实识别结果。”"
)

heading("8 依据与后续维护")
paragraph(
    "需求依据：2026-12-19 本次讨论中确认的新工程边界、双摄身份、30fps 目标与暂定显示布局。"
    "本表新增的字段名及逻辑模块名用于统一表达，不声称它们已经存在于旧代码或现行线上协议。"
)
paragraph(
    "本地参考：① FPGA_V3.1/rtl/board/fpga_gsv1_top.v、rtl/display/m361_source_map.v、"
    "rtl/reuse/fram_buf.v；② FPGA_V3.1/PDS2025_COMPAT.md。定位要点：旧输入映射、"
    "三缓冲实际分支及新版工具验证边界。"
)
paragraph(
    "板卡资料目录：D:\\BaiduNetdiskDownload\\盘古50K开发板。"
    "《MES50HP开发板硬件使用手册_1V1》2.2.1、2.2.2、2.2.3、3.3.2 节用于核对器件、时钟、"
    "DDR3 和 MS7210；《10_OV5640双目摄像头实验例程v1》10.4.1 节给出配套 720p30 RGB565 配置说明。"
    "这些是设计参考，不代替当前实物验证。"
)
paragraph(
    "后续确定接口、布局、算法类别或结果时效策略时更新版本。摄像头身份不得随意交换；"
    "确需变更时同步更新 FPGA、ARM、协议和显示对照表。暂不定义物理通信接口、字段字节布局、"
    "预警阈值、准确率门槛、时延上限或资源余量。"
)

OUTPUT.parent.mkdir(parents=True, exist_ok=True)
parser = argparse.ArgumentParser()
parser.add_argument("--replace", action="store_true")
args = parser.parse_args()
if OUTPUT.exists() and not args.replace:
    raise FileExistsError(f"Refusing to overwrite existing document: {OUTPUT}")
doc.save(OUTPUT)
print(OUTPUT)
