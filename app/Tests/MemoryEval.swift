import Foundation
import Testing
@testable import Newhome

/// 记忆召回的考题：120 条记忆、70 句平常话（12-17 让另一个模型出的，联想词也是它只看记忆、没看问题写的）。
/// 改检索以前先跑一遍，分数打在日志里（✔ 那行），不能比现在低
struct MemoryEval {
    private struct Paper: Decodable {
        struct M: Decodable { var id: Int; var text: String; var kind: String; var cues: String }
        struct Q: Decodable { var q: String; var need: [Int]; var type: String }
        var memories: [M]; var questions: [Q]
    }

    private func vault(_ p: Paper, cues: Bool) async throws -> (Vault, [String: Int]) {
        let v = try Vault(at: URL.temporaryDirectory.appending(path: UUID().uuidString), protect: false)
        var ids: [String: Int] = [:]
        for m in p.memories {
            var f = Memo.Facts(text: m.text, subject: .user, kind: Memo.Kind(rawValue: m.kind) ?? .unknown, proof: .selfSaid)
            if cues { f.cues = m.cues }
            ids[try await v.add(f, ai: "main", project: nil, by: "ai").id] = m.id
        }
        return (v, ids)
    }

    @Test func 平常话想得起来() async throws {
        let p = try JSONDecoder().decode(Paper.self, from: Data(MemoryEval.paper.utf8))
        func score(_ name: String, cues: Bool, _ find: (Vault, String) async throws -> [Memo]) async throws -> Double {
            let (v, ids) = try await vault(p, cues: cues)
            var hit: [String: Int] = [:], all: [String: Int] = [:], brought = 0, idle = 0
            for q in p.questions {
                let got = Set(try await find(v, q.q).compactMap { ids[$0.id] })
                if q.need.isEmpty { idle += got.count; continue }
                brought += got.count
                for k in [q.type, "all"] { hit[k, default: 0] += q.need.filter(got.contains).count; all[k, default: 0] += q.need.count }
            }
            let kinds = all.keys.sorted().map { "\($0) \(hit[$0] ?? 0)/\(all[$0] ?? 0)" }.joined(separator: "，")
            print("✔ 召回评测 \(name)：\(kinds)；每句带 \(Double(brought * 10 / 60) / 10) 条，没答案的带 \(Double(idle) / 10) 条")
            return Double(hit["all"] ?? 0) / Double(max(all["all"] ?? 1, 1))
        }
        let old = try await score("按词", cues: false) { v, q in try await v.search(q, scopes: [Vault.daily], limit: 10, usable: true) }
        let one = try await score("加单字", cues: false) { v, q in try await v.hunt(q, scopes: [Vault.daily], limit: 10) }
        let two = try await score("加单字和联想词", cues: true) { v, q in try await v.hunt(q, scopes: [Vault.daily], limit: 10) }
        await Sense.prepare([.simplifiedChinese])
        if Sense.ready != nil {
            for floor in [Float(-1), 0.1, 0.2, 0.3] {
                _ = try await score("只按意思 门槛 \(floor)", cues: true) { v, q in try await v.fillVectors(); return try await v.near(q, scopes: [Vault.daily], limit: 12, floor: floor) }
            }
            let three = try await score("三样合起来", cues: true) { v, q in try await v.fillVectors(); return Array(try await v.blend(q, scopes: [Vault.daily], limit: 40, semantic: true).prefix(10)) }
            let bare = try await score("没有联想词，按字加按意思", cues: false) { v, q in try await v.fillVectors(); return Array(try await v.blend(q, scopes: [Vault.daily], limit: 40, semantic: true).prefix(10)) }
            #expect(three >= two - 0.02 && bare >= one - 0.02)
        }
        #expect(one > old && two >= one - 0.02 && two >= 0.85, "按词 \(old) 加单字 \(one) 加联想词 \(two)")
    }

    static let paper = ##"""
{"memories":[
{"id": 1, "text": "吃虾会起全身风团，连用虾壳熬的高汤也碰不得。", "kind": "fact", "cues": "海鲜 过敏 点菜 火锅 喝汤 忌口"},
{"id": 2, "text": "小时候打青霉素起过全身皮疹，后来一直按药物过敏登记。", "kind": "fact", "cues": "过敏史 看病 开处方 输液 抗生素"},
{"id": 3, "text": "妈妈有二型糖尿病，平时吃药控制，最近空腹血糖还算稳。", "kind": "fact", "cues": "慢病 复诊 化验 控糖 体检"},
{"id": 4, "text": "爸爸右耳听力下降，并排说话时坐他左边他更容易听清。", "kind": "fact", "cues": "助听器 座位 聊天 耳背 饭桌"},
{"id": 5, "text": "坚决别在家庭聚会的发言里提表哥借钱没还的事。", "kind": "boundary", "cues": "亲戚 饭局 祝酒 欠款 台词"},
{"id": 6, "text": "女儿生日是六月十七号，她喜欢当天放学回家再拆礼物。", "kind": "fact", "cues": "娃 蛋糕 庆生 惊喜 送什么"},
{"id": 7, "text": "团团遇到鞭炮会钻到床底下，过年那几晚得提前关窗。", "kind": "fact", "cues": "烟花 除夕 巨响 猫咪 吓着"},
{"id": 8, "text": "点牛肉粉一定去香菜，汤里捞过也还是能尝出味道。", "kind": "preference", "cues": "外卖 点单 米线 不要葱 忌口"},
{"id": 9, "text": "女儿坐长途大巴容易晕车，学校春游也得请老师安排靠前。", "kind": "fact", "cues": "校车 研学 出远门 座位 晕吐"},
{"id": 10, "text": "戴乳胶手套会起疹子，牙科检查前也要先跟医生说。", "kind": "fact", "cues": "看牙 洗牙 过敏 橡胶 诊所"},
{"id": 11, "text": "发朋友圈可以晒女儿做的东西，绝对别发她能认出脸的照片。", "kind": "boundary", "cues": "晒娃 合影 隐私 露脸 打码 发动态"},
{"id": 12, "text": "外婆是十一月九号生日，每年这天都想亲自给她打电话。", "kind": "fact", "cues": "姥姥 庆生 提醒我 祝寿 问候"},
{"id": 13, "text": "在锦禾物业做收费员，月底最后一个工作日要核对收款。", "kind": "fact", "cues": "上班 月底账 对账 缴费 交班 盘账"},
{"id": 14, "text": "周六的八段锦在文化馆小厅练，下雨也照常在那里集合。", "kind": "fact", "cues": "晨练 养生操 周末 室内 活动室"},
{"id": 15, "text": "小区的旧衣回收箱撤了，攒下来的冬衣还放在玄关。", "kind": "state", "cues": "捐衣 断舍离 闲置 门口 哪儿捐"},
{"id": 16, "text": "喜欢喝燕麦拿铁，点单时通常选热的和最小一杯。", "kind": "preference", "cues": "咖啡 小杯 喝什么 咖啡店 少一点"},
{"id": 17, "text": "蒸烤箱最近一开就跳闸，拔了插头等售后上门检查。", "kind": "state", "cues": "电器 维修 报修 断电 保修"},
{"id": 18, "text": "打算考初级会计，报完名以后还只做了第一章的练习。", "kind": "state", "cues": "考证 备考 刷题 进度 复习"},
{"id": 19, "text": "和王姐说好了团购橙子到货前先过秤，按斤数平摊。", "kind": "agreement", "cues": "拼单 水果 分账 到货了 称重 邻居"},
{"id": 20, "text": "家里的阳台番茄已经开花，周末准备给长高的枝条搭架。", "kind": "state", "cues": "种菜 西红柿 盆栽 支架 浇水"},
{"id": 21, "text": "上次在青龙湖坐了靠水的木平台，觉得那儿很适合发呆。", "kind": "event", "cues": "散步 湖边 清静 吹风 周末去哪"},
{"id": 22, "text": "妈妈的老花镜落在自家鞋柜上，说下次过来再顺手拿。", "kind": "state", "cues": "眼镜 忘带 找东西 门口 串门"},
{"id": 23, "text": "上回借走的绘本《团圆》已经还给同事，夹页也没落下。", "kind": "event", "cues": "还书 借阅 图画书 处理完 借东西"},
{"id": 24, "text": "和楼下裁缝说好，改裤脚只收原边，保留牛仔裤的磨白。", "kind": "agreement", "cues": "改衣 裤腿 原样 裁衣店 取衣服"},
{"id": 25, "text": "团团是只橘猫，下午一见光就爱在次卧窗台上趴着。", "kind": "fact", "cues": "猫咪 晒太阳 找猫 客房 打盹"},
{"id": 26, "text": "平常周三晚上给妈妈打电话，她跳完广场舞才方便接。", "kind": "agreement", "cues": "联系家里 问候 通话 跳舞 固定时间"},
{"id": 27, "text": "每晚刷完牙就吃医生开的降压药，防忘药盒放在洗手台边。", "kind": "fact", "cues": "高血压 睡前 卫生间 服药 漏服"},
{"id": 28, "text": "出门代步的小白车停在地库负二层，车位号是二一七。", "kind": "fact", "cues": "找车 停车场 地下室 停哪了 自驾"},
{"id": 29, "text": "替同事阿琴垫的九十块午饭钱，她说发工资当天转回来。", "kind": "agreement", "cues": "餐费 报销 转账 先付 还款 发薪"},
{"id": 30, "text": "最近睡前在看《长安的荔枝》，书签夹在第三章开头。", "kind": "state", "cues": "读书 看到哪 小说 马伯庸 翻书"},
{"id": 31, "text": "想在公司年会上唱《送别》，前奏太长的版本会跟不上。", "kind": "preference", "cues": "节目 排练 伴奏 选歌 独唱 彩排"},
{"id": 32, "text": "右腿膝盖下楼会疼，出门遇到长楼梯会找电梯走。", "kind": "fact", "cues": "关节 腿疼 台阶 爬楼 无障碍"},
{"id": 33, "text": "空腹吃辣容易反酸烧胃，早班前通常先垫两口馒头。", "kind": "fact", "cues": "早餐 胃不舒服 烧心 重口味 先吃点"},
{"id": 34, "text": "床头阅读灯换成了暖黄色，半夜开起来眼睛舒服些。", "kind": "event", "cues": "卧室 台灯 夜读 起夜 暖光"},
{"id": 35, "text": "跑步鞋要选宽楦，普通楦在右脚小趾那儿会磨出泡。", "kind": "preference", "cues": "运动鞋 试鞋 脚宽 挤脚 买鞋"},
{"id": 36, "text": "冲泡的茉莉花茶放在餐边柜底层，跟备用马克杯挨着。", "kind": "fact", "cues": "泡茶 待客 茶叶 杯子 柜子"},
{"id": 37, "text": "女儿上学那天的校服和红领巾，头天晚上都让她自己摆好。", "kind": "agreement", "cues": "开学 穿什么 升旗 睡前准备 收书包"},
{"id": 38, "text": "给新同事发语音前习惯先问方不方便，自己也更爱收文字。", "kind": "preference", "cues": "发消息 打字 能听吗 聊天习惯 新员工"},
{"id": 39, "text": "小区车闸换系统后识别慢，开到白线前得稍停一下。", "kind": "fact", "cues": "进车库 门禁 车牌 抬杆 入口"},
{"id": 40, "text": "在学用手机给老照片去划痕，先拿自己小时候那张练手。", "kind": "state", "cues": "修图 相册 旧相片 修复 扫描"},
{"id": 41, "text": "工作日午休会趴桌上睡二十分钟，耳机定时一响就起来。", "kind": "fact", "cues": "午睡 打盹 工位 闹钟 中午"},
{"id": 42, "text": "爸妈家电费由弟弟交，自家每月帮他们续手机话费。", "kind": "agreement", "cues": "账单 给家里 缴费 充值 分工"},
{"id": 43, "text": "小阳台吹进来的烟味让人难受，最不爱有人在楼道抽烟。", "kind": "preference", "cues": "二手烟 邻居 通风 禁烟 开窗"},
{"id": 44, "text": "每次寄快递都顺路下楼拿件，通常等晚饭后一起办。", "kind": "fact", "cues": "取件 退货 驿站 包裹 饭后"},
{"id": 45, "text": "拖地时团团爱追湿拖把，开干前会先把它抱去书房。", "kind": "fact", "cues": "打扫 搞卫生 猫咪 擦地 关门"},
{"id": 46, "text": "不喜欢被叫姐，熟人和单位里的年轻人都叫她小许。", "kind": "preference", "cues": "怎么称呼 叫我啥 许老师 喊名字 同事"},
{"id": 47, "text": "忘记带工牌时可以用手机签到，前台的小吴教过一遍。", "kind": "fact", "cues": "打卡 门禁卡 考勤 忘拿 上班"},
{"id": 48, "text": "腊八那次煮粥放多了红枣，后来全家都说甜得不用再加糖。", "kind": "event", "cues": "八宝粥 熬粥 甜度 配料 年俗"},
{"id": 49, "text": "洗衣机过滤网刚清过，之前洗完黑裤子总粘一层白毛。", "kind": "event", "cues": "洗衣服 掉毛 清理 毛絮 深色衣服"},
{"id": 50, "text": "睡午觉怕错过接娃，会给手机另设一个下午四点的闹钟。", "kind": "fact", "cues": "放学 定个铃 别睡过 幼儿园 接孩子"},
{"id": 51, "text": "换季时会先把捐给社区的衣物洗干净，再在袋上写尺码。", "kind": "fact", "cues": "旧衣 回收 打包 公益 标大小"},
{"id": 52, "text": "和阿雯约好把各自做的面包分半个，明早上班时交换。", "kind": "agreement", "cues": "烘焙 早餐 同事 尝尝 带吃的"},
{"id": 53, "text": "之前换下来的旧车钥匙还在电视柜的空饼干盒里。", "kind": "state", "cues": "找钥匙 备用 遥控器 收纳 盒子"},
{"id": 54, "text": "女儿最近在学校练排球，回家偶尔拿气球练垫球。", "kind": "state", "cues": "体育课 课后活动 球类 校队 练球"},
{"id": 55, "text": "喜欢买刚出炉的芝麻烧饼，从菜场出来会绕过去看一眼。", "kind": "preference", "cues": "早餐 烤饼 趁热 买菜 点心"},
{"id": 56, "text": "办公室抽屉里有把蓝色折叠伞，平时借人用完就放回去。", "kind": "fact", "cues": "下雨 借雨伞 工位 防雨 归还"},
{"id": 57, "text": "今年单位体检按部门排日期，收费窗口这组还没收到通知。", "kind": "state", "cues": "查身体 健康检查 排期 轮到没 医院"},
{"id": 58, "text": "公司发的台历拿回家给了女儿，她在背面练算术。", "kind": "event", "cues": "日历 废纸 草稿 数学 文具"},
{"id": 59, "text": "周二下班轮到老周做晚饭，其他工作日按谁先到家算。", "kind": "agreement", "cues": "今晚吃啥 谁下厨 做菜 分工 买菜"},
{"id": 60, "text": "卖掉旧书架后腾出来的墙边，还留着几个没补的钉孔。", "kind": "state", "cues": "墙面 修补 装修 二手家具 刷漆"},
{"id": 61, "text": "团团坐过一次网约车去打疫苗，回程一路缩在包里没出声。", "kind": "event", "cues": "猫咪 宠物医院 打针 外出 叫车"},
{"id": 62, "text": "钥匙扣上挂着女儿手工课做的塑料小鱼，掉漆了也舍不得换。", "kind": "fact", "cues": "挂件 纪念品 娃做的 开门 随身物件"},
{"id": 63, "text": "吃油条喜欢蘸咸豆花，甜豆花单吃反倒觉得也可以。", "kind": "preference", "cues": "早餐 早点摊 豆腐脑 咸口 搭配"},
{"id": 64, "text": "上回忘了带商场停车券，后来拿小票去服务台补领了一张。", "kind": "event", "cues": "停车费 免费停车 购物凭证 客服 缴费"},
{"id": 65, "text": "女儿周日下午三点上硬笔课，地点是少年宫东门二楼。", "kind": "fact", "cues": "书法 练字 兴趣班 课表 去哪接"},
{"id": 66, "text": "上硬笔课要带田字格纸，老师说这周改用蓝色水笔。", "kind": "state", "cues": "练字 文具 作业纸 带什么 签字笔"},
{"id": 67, "text": "和老周说好这周硬笔课他送，自己四点半在东门接。", "kind": "agreement", "cues": "接娃 课后 练字 谁接谁送 碰头"},
{"id": 68, "text": "元旦准备带爸妈去邻市看舅舅，约了中午十二点到。", "kind": "agreement", "cues": "跨年假期 走亲戚 串门 几点到 自驾"},
{"id": 69, "text": "妈妈坐自家车习惯坐后排右侧，那里上下车更顺脚。", "kind": "preference", "cues": "座位 出行 接老人 副驾 坐哪儿"},
{"id": 70, "text": "舅舅家楼口台阶陡，爸爸说这趟要带他的折叠手杖。", "kind": "state", "cues": "拐杖 走亲戚 老人出门 不好走 行李"},
{"id": 71, "text": "团团每天早上七点吃第一顿，晚饭提前喂了也会去碗边等。", "kind": "fact", "cues": "猫咪 喂猫 饭点 定时 猫盆"},
{"id": 72, "text": "暂时改喂兽医开的肠胃粮，团团的零食都收进了顶柜。", "kind": "state", "cues": "猫粮 换粮 忌口 宠物医院 猫咪"},
{"id": 73, "text": "元旦出门那天托邻居小赵来喂团团，备用钥匙在她手上。", "kind": "agreement", "cues": "上门喂猫 假期 宠物照看 开门 托人帮忙"},
{"id": 74, "text": "打算把洗衣机旁边的空位做成储物区，净宽只有四十八厘米。", "kind": "state", "cues": "收纳 量尺寸 夹缝 置物架 阳台改造"},
{"id": 75, "text": "洗衣区地上偶尔积水，储物架底层想离地至少十厘米。", "kind": "preference", "cues": "防潮 置物架 架脚 拖地 垫高"},
{"id": 76, "text": "老周同意洗衣区添置一个储物架，两人说好最多花两百。", "kind": "agreement", "cues": "收纳 预算 置物架 买家具 多少钱"},
{"id": 77, "text": "部门春游预算是每人八十，交通和午饭都要从这笔里出。", "kind": "state", "cues": "团建 踏青 人均 车费 餐费 经费"},
{"id": 78, "text": "部门的刘姐吃素，部门聚餐给她单点时连肉汤也别放。", "kind": "fact", "cues": "团建 忌口 点菜 无荤 菜单"},
{"id": 79, "text": "这回部门春游定在周一，大家上午九点在单位门口集合。", "kind": "agreement", "cues": "团建 踏青 碰头 几点出发 签到"},
{"id": 80, "text": "弟弟过年值班，约好除夕晚上八点视频一起吃年夜饭。", "kind": "agreement", "cues": "跨年 守岁 远程团圆 通话 春节排班"},
{"id": 81, "text": "妈妈过年想少下厨，说年夜饭让老周负责包饺子。", "kind": "preference", "cues": "春节菜单 团圆饭 谁下厨 和面 馅儿"},
{"id": 82, "text": "今年年夜饭准备在爸妈家吃，饭桌最多摆下六把椅子。", "kind": "agreement", "cues": "春节 团圆饭 几个人 座位 聚餐地点"},
{"id": 83, "text": "每周五下班要接女儿去游泳，进场前得在小程序上约时段。", "kind": "fact", "cues": "泳池 预约 接娃 运动课 订场"},
{"id": 84, "text": "女儿原来那副泳镜鼻桥断了，新买的一副放在玄关换鞋凳下。", "kind": "state", "cues": "游泳 装备 找东西 进门处 新眼镜"},
{"id": 85, "text": "下月物业大厅要停电半天，窗口那几个小时只能手写收据。", "kind": "fact", "cues": "断电 缴费 现金 开票 临时办公"},
{"id": 86, "text": "和主管约好停电当天记录每张收据的号码，来电再逐笔补录。", "kind": "agreement", "cues": "断电 对账 手工记账 流水号 恢复系统"},
{"id": 87, "text": "老周不爱在商场试衣服，平时买上衣更习惯按旧尺码下单。", "kind": "fact", "cues": "网购 买衣服 男装 多大号 退换货"},
{"id": 88, "text": "以前在社区超市做过两年理货，换到物业后才开始上早班。", "kind": "fact", "cues": "简历 上一份工 工作经历 摆货 转行"},
{"id": 89, "text": "一家人住在合肥瑶海区，爸妈家坐公交过去大概四十分钟。", "kind": "fact", "cues": "住哪 老城区 回父母家 车程 公共交通"},
{"id": 90, "text": "冰箱侧面夹着一张全家福，是前年中秋在爸妈家客厅拍的。", "kind": "fact", "cues": "照片 家庭合影 团圆 相框 找照片"},
{"id": 91, "text": "年底想给客厅窗帘做清洁，先拆下了靠阳台那一幅。", "kind": "state", "cues": "大扫除 布帘 洗一下 晾晒 家务"},
{"id": 92, "text": "平时炖汤爱加白胡椒，女儿那一碗会先盛出来。", "kind": "preference", "cues": "煲汤 调味 辛辣 给娃做饭 分碗"},
{"id": 93, "text": "开会时最受不了别人打断自己，尤其是刚说到具体数字的时候。", "kind": "preference", "cues": "发言 插话 汇报 报数 让我说完"},
{"id": 94, "text": "有个绿色保温杯一直放单位，杯盖靠内侧磕出一点白印。", "kind": "fact", "cues": "水杯 办公室 喝水 找杯子 茶水间"},
{"id": 95, "text": "和弟弟约好今年不给彼此买过年礼物，各自给爸妈带点吃的。", "kind": "agreement", "cues": "春节 年货 拜年 送长辈 兄妹"},
{"id": 96, "text": "换过一次燃气表电池，当时用的是厨房杂物盒里的五号电池。", "kind": "event", "cues": "煤气 没气了 低电量 换电源 灶台"},
{"id": 97, "text": "做红烧菜喜欢少放酱油，觉得颜色太深看着没食欲。", "kind": "preference", "cues": "做饭 调味 老抽 上色 菜谱"},
{"id": 98, "text": "团团的爪子要趁它午睡时剪，醒着只肯给剪前爪。", "kind": "fact", "cues": "猫咪 修指甲 打盹 后脚 宠物护理"},
{"id": 99, "text": "女儿二年级时参加过学校合唱，演出那天忘把发卡带回家。", "kind": "event", "cues": "文艺汇演 唱歌 头饰 小学 舞台"},
{"id": 100, "text": "晚饭后偶尔和老周沿河散步，入冬后走到桥头就折返。", "kind": "fact", "cues": "饭后 走走 河边 天冷 遛弯"},
{"id": 101, "text": "手机壳用了三年已经发黄，打算等钢化膜翘边了一起换。", "kind": "state", "cues": "贴膜 保护套 手机配件 换新的 边角"},
{"id": 102, "text": "看剧偏爱家长里短的群像戏，一集太长就容易看睡着。", "kind": "preference", "cues": "电视剧 追剧 家庭剧 片长 想看啥"},
{"id": 103, "text": "菜市场卖豆腐的摊位从东门挪到中间，现在紧挨着卖蛋的。", "kind": "fact", "cues": "买菜 豆制品 鸡蛋 在哪买 换地方"},
{"id": 104, "text": "物业员工的换班要先在群里说一声，上次和小周互换的是周四。", "kind": "fact", "cues": "调班 排班表 工作群 值班 代班"},
{"id": 105, "text": "奶奶以前教过她搓汤圆，现在每年冬至还会照那个手法做。", "kind": "fact", "cues": "糯米粉 包馅 老做法 圆子 节气"},
{"id": 106, "text": "上回去修电热水壶，师傅说壶盖松动是卡扣裂了。", "kind": "event", "cues": "烧水 小家电 维修 配件 盖不紧"},
{"id": 107, "text": "出门洗头不喜欢理发店推销办卡，一听到就想早点结账。", "kind": "preference", "cues": "美发 剪头发 充会员 别劝了 付钱"},
{"id": 108, "text": "爸爸最近迷上在手机上看钓鱼视频，还专门买了一个桌面支架。", "kind": "state", "cues": "刷短视频 看渔获 追直播 屏幕 新爱好"},
{"id": 109, "text": "卧室门后贴着女儿画的身高线，最近一次已经标到一米三。", "kind": "fact", "cues": "量个头 长高了 成长记录 尺子 墙上记号"},
{"id": 110, "text": "打算用剩下的毛线织一个杯垫，目前只起了第一圈。", "kind": "state", "cues": "编织 手作 针线活 钩针 做到哪"},
{"id": 111, "text": "不喜欢把工作上的吐槽发到家庭群，怕长辈看了跟着操心。", "kind": "boundary", "cues": "抱怨上班 家人聊天 发牢骚 私聊 别转发"},
{"id": 112, "text": "上回同事送的桂花蜜还没开封，说是留着天气暖了做凉糕。", "kind": "state", "cues": "甜点 花香 糖浆 做点心 等开春"},
{"id": 113, "text": "妈妈习惯把重要的缴费票据收进日历下的旧月饼盒。", "kind": "fact", "cues": "收据 找凭证 账单 整理单据 藏哪了"},
{"id": 114, "text": "上个月在单位修过一次订书机，把卡在轨道里的旧钉抠出来了。", "kind": "event", "cues": "办公用品 装订 卡住了 拔钉 文具"},
{"id": 115, "text": "老周周末早上爱在家煮挂面，通常给每个人卧一个鸡蛋。", "kind": "fact", "cues": "早餐 面条 荷包蛋 休息日 下厨"},
{"id": 116, "text": "上回骑共享单车穿过步行街有点挤，回来时绕了后面的小路。", "kind": "event", "cues": "骑车 绕行 逛街 人多 回程路线"},
{"id": 117, "text": "想把家里的备用纽扣分盒收好，已经留了两个空药瓶。", "kind": "state", "cues": "扣子 针线盒 收纳 缝衣服 分类"},
{"id": 118, "text": "女儿不太爱喝白水，学校的水壶换成带吸管的以后喝得多些。", "kind": "fact", "cues": "饮水 杯子 带水 上课 补水"},
{"id": 119, "text": "买鱼时习惯请摊主去鳞剖好，回家只想用清水再冲一遍。", "kind": "preference", "cues": "买菜 水产 杀鱼 处理干净 准备食材"},
{"id": 120, "text": "和楼下便利店老板说好，漏拿的那袋米下次路过直接取。", "kind": "agreement", "cues": "买粮 取货 忘带走 小卖部 顺路"}
],"questions":[
{"q": "锦禾物业月底核对收款是卡在哪一天来着？", "need": [13], "type": "literal"},
{"q": "明早下雨，八段锦是在小厅还是换地方？", "need": [14], "type": "literal"},
{"q": "我攒的那袋冬衣还能拿去塞旧衣回收箱吗？", "need": [15], "type": "literal"},
{"q": "给我点杯燕麦拿铁，按我平常那样。", "need": [16], "type": "literal"},
{"q": "售后还没来，我现在能插上蒸烤箱试一下吗？", "need": [17], "type": "literal"},
{"q": "我今晚接着学初级会计，还剩哪章开始往下做？", "need": [18], "type": "literal"},
{"q": "团购橙子要是到了，我跟王姐说好了怎么分账来着？", "need": [19], "type": "literal"},
{"q": "阳台番茄周末是不是有件事要弄？", "need": [20], "type": "literal"},
{"q": "我还想去青龙湖上次坐的那个位置，你记得在哪吗？", "need": [21], "type": "literal"},
{"q": "老花镜还在我这儿吧，我一会儿给她带过去。", "need": [22], "type": "literal"},
{"q": "绘本《团圆》我是不是已经还给人家了？", "need": [23], "type": "literal"},
{"q": "去取改裤脚那条裤子的时候，主要看他们有没有按我说的怎么弄？", "need": [24], "type": "literal"},
{"q": "这会儿太阳刚照进来，猫多半在哪儿躺着？", "need": [25], "type": "oneword"},
{"q": "平常礼拜几跟妈通话来着，几点打比较方便？", "need": [26], "type": "oneword"},
{"q": "我都准备躺下了，每天睡前那片药一般搁哪儿？", "need": [27], "type": "oneword"},
{"q": "我到地库了，自家车停哪一格呀？", "need": [28], "type": "oneword"},
{"q": "阿琴之前说哪天把我代付的钱打过来？", "need": [29], "type": "oneword"},
{"q": "昨晚那本书我翻到哪儿了，接着读就行。", "need": [30], "type": "oneword"},
{"q": "单位联欢我想报的那首歌叫什么来着？", "need": [31], "type": "oneword"},
{"q": "我下台阶发酸的是哪条腿来着？", "need": [32], "type": "oneword"},
{"q": "一早还没吃东西，来口辣的，我这胃又得闹吧？", "need": [33], "type": "oneword"},
{"q": "我睡觉旁边那盏灯后来换成什么色了？", "need": [34], "type": "oneword"},
{"q": "买双平时慢跑穿的鞋，小脚趾老挤，上次说选哪种来着？", "need": [35], "type": "oneword"},
{"q": "有股花香的那包茶在哪儿，客人来了我给泡点。", "need": [36], "type": "oneword"},
{"q": "我想吃碗馄饨，帮我跟店里确认下汤底有什么海鲜。", "need": [1], "type": "paraphrase"},
{"q": "诊所表上问我以前对哪种抗生素有不良反应，这一栏怎么写来着？", "need": [2], "type": "paraphrase"},
{"q": "想给我妈带点喝的，店里有全糖和无糖的，给她拿哪种合适？", "need": [3], "type": "paraphrase"},
{"q": "和我爸并排坐着聊天，我坐哪一侧他听着省劲一点？", "need": [4], "type": "paraphrase"},
{"q": "除夕轮到我讲两句，想说大家这些年怎么互相搭把手，有哪段得绕过去？", "need": [5], "type": "paraphrase"},
{"q": "我给小孩订了份惊喜，得选哪天傍晚送到家？", "need": [6], "type": "paraphrase"},
{"q": "楼下又开始放炮仗了，小橘不见了，我先去哪儿找？", "need": [7], "type": "paraphrase"},
{"q": "给我点碗牛肉粉呗，帮我写好备注。", "need": [8], "type": "paraphrase"},
{"q": "这次研学要坐两个钟头的大巴，帮我写一句给班主任，拜托她排座时照顾一下我家这个。", "need": [9], "type": "paraphrase"},
{"q": "明早去洗牙，预约单上要写对哪些材料有反应，我该填啥？", "need": [10], "type": "paraphrase"},
{"q": "娃捧着自己捏的小杯子那张我想往朋友圈放，怎么裁比较合适？", "need": [11], "type": "paraphrase"},
{"q": "我想在明年日历上给姥姥留一天，到了就拨给她，标哪天呀？", "need": [12], "type": "paraphrase"},
{"q": "明天上学穿的那一套我现在要先给孩子准备好吗？", "need": [37], "type": "paraphrase"},
{"q": "给刚来的小陈说一下明天怎么交接，我是直接录一段还是打字发？", "need": [38], "type": "paraphrase"},
{"q": "怎么我一开到小区入口杆子就不抬，之前是在哪儿等一下来着？", "need": [39], "type": "paraphrase"},
{"q": "我想接着练修扫描件，先找哪张图出来？", "need": [40], "type": "paraphrase"},
{"q": "午饭刚吃完，想像平时那样眯会儿，给我设多久？", "need": [41], "type": "paraphrase"},
{"q": "我给二老的日常账单负责哪项来着，别又跟我弟交重了。", "need": [42], "type": "paraphrase"},
{"q": "楼上那位又站在公共过道吞云吐雾，帮我写句客气点的，让他换个地方。", "need": [43], "type": "paraphrase"},
{"q": "我手头一箱东西要退，还得去驿站取包裹，照我平常什么时候一块办？", "need": [44], "type": "paraphrase"},
{"q": "我想把地板擦了，小橘老来扑那根杆子，我平时先把它安置在哪儿？", "need": [45], "type": "paraphrase"},
{"q": "窗口新来那小姑娘老喊我许姐，帮我回一句让她换个叫法。", "need": [46], "type": "paraphrase"},
{"q": "我到单位才发现胸牌没拿，今天怎么打卡？", "need": [47], "type": "paraphrase"},
{"q": "想复刻上回煮的那锅杂粮甜粥，哪个料比那次少抓一把？", "need": [48], "type": "paraphrase"},
{"q": "那条深色长裤洗完总沾一身絮，机器上我已经处理过哪个地方了？", "need": [49], "type": "paraphrase"},
{"q": "我再躺一会儿，下午还有接孩子那趟，平常那个备用提醒是几点来着？", "need": [50], "type": "paraphrase"},
{"q": "这几件毛衣打算捐掉，我平常怎么打包的？", "need": [51], "type": "paraphrase"},
{"q": "昨晚烤的吐司切好了，同事那份今天几时给她，留多少来着？", "need": [52], "type": "paraphrase"},
{"q": "把这周日娃练字那趟给我捋一下，啥时候去、带啥、谁管接送？", "need": [65, 66, 67], "type": "multi"},
{"q": "元旦去我舅那趟我想提前安排一下，约的几点、我妈坐哪里、我爸要捎什么？", "need": [68, 69, 70], "type": "multi"},
{"q": "元旦那天帮我把团团的早饭交代给上门的人，几点给、开哪袋、是谁来着？", "need": [71, 72, 73], "type": "multi"},
{"q": "我想搜个洗衣机边上能塞下的架子，宽度、底下留多高、多少钱以内来着？", "need": [74, 75, 76], "type": "multi"},
{"q": "帮我把部门春游要发群里的集合信息和人均开销写上，再留一句点饭时怎么照顾刘姐。", "need": [77, 78, 79], "type": "multi"},
{"q": "除夕那顿帮我理一下在哪儿吃、谁包饺子、几时把我弟的视频接上。", "need": [80, 81, 82], "type": "multi"},
{"q": "这周五下班直接带她下水，我得先在手机上做什么，新换的那副眼罩又在哪儿？", "need": [83, 84], "type": "multi"},
{"q": "大厅下个月那半天没电，帮我按断电的时候和恢复以后各写一句收款怎么处理。", "need": [85, 86], "type": "multi"},
{"q": "白墙拍出来偏蓝，手机上怎么调回来？", "need": [], "type": "none"},
{"q": "纸飞机机头怎么折才不容易栽下来？", "need": [], "type": "none"},
{"q": "我刚刷到一句‘见贤思齐’，后半句是啥来着？", "need": [], "type": "none"},
{"q": "我第一次看到气泡水倒进杯子里那么多泡，这个和汽水是一回事吗？", "need": [], "type": "none"},
{"q": "朋友问我围棋是谁先下，我愣是没答上来，你知道吗？", "need": [], "type": "none"},
{"q": "我想拿旧报纸叠个收果皮的小盒，怎么叠？", "need": [], "type": "none"},
{"q": "英文里‘先到先得’怎么说？", "need": [], "type": "none"},
{"q": "我手上蹭了蓝色印章，普通肥皂搓不掉，怎么洗？", "need": [], "type": "none"},
{"q": "九十六除以八我一下算卡住了，等于多少？", "need": [], "type": "none"},
{"q": "刚在街上看到有人倒着走，倒走和正常走用到的肌肉差得多吗？", "need": [], "type": "none"}
]}
"""##
}
